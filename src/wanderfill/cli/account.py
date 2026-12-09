"""The account as the server has it: whoami, export, state and share.

All four only read the profile. ``export`` and ``share`` write local files (the dump, the
cards); nothing here sends a write. ``share`` is one of the three commands that may read
through the cache, for its numbers are the profile's own and only drawn.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from ..api.errors import VerificationFailed
from . import common
from .common import _net_flags


def cmd_whoami(args) -> int:
    """Which account does this token belong to?

    Answered with ``status-quick`` rather than ``status``, because ``status``
    replies ``{result, status, admin}`` and no account id at all. The id is the
    whole question: now that a token can come from a file, "the token works" is
    not the same as "the token is the account you think it is".
    """
    c = common._client(args)
    print(json.dumps(c.status_quick(), indent=1, ensure_ascii=False)[:2000])
    return 0


def cmd_export(args) -> int:
    c = common._client(args)
    print("reading catalogue and profile state...", file=sys.stderr)
    regions = c.regions()
    # Strict: an export is what the profile is compared with later. A reply without its
    # list, read as empty, would be saved as a profile with nothing marked on it.
    visited = sorted(c.visited_region_ids(strict=True))
    data = {
        "account": c.account_id(),
        "regions_in_catalogue": len(regions),
        "visited_regions": visited,
        "visited_dare": sorted(c.visited_dare_ids(strict=True)),
        "countries": c.countries(),
    }
    if args.full:
        print(f"reading visits for {len(visited)} regions...", file=sys.stderr)
        # Live: an export is the rollback reference, and never comes from a cache.
        data["visits"] = {
            str(r): [
                {
                    "id": v.id,
                    "from": v.date_from.isoformat() if v.date_from else None,
                    "to": v.date_to.isoformat() if v.date_to else None,
                    "quality": v.quality, "trip_id": v.trip_id,
                }
                for v in vs
            ]
            for r, vs in c.visits_for_regions(visited).items()
        }
    out = Path(args.out) if args.out else None
    text = json.dumps(data, indent=1, ensure_ascii=False, default=str)
    if out:
        # `workspace/` is gitignored, so a fresh clone does not have it: without this, the
        # first export would fail after all its reads, on the step that matters.
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text, encoding="utf-8")
        print(f"wrote {out} ({len(text):,} bytes)")
    else:
        print(text)
    return 0


def cmd_state(args) -> int:
    """Read-only view of the hand-ticked lists, which nothing derives for you.

    These exist because two of them were found sitting at or near zero on a
    profile with 391 regions: nothing fills KYE or a series in from your visits,
    so an unread list looks identical to a list you have nothing for.
    """
    c = common._client(args)

    kye = c.kye()
    ticked, total = len(kye.get("visited", [])), kye.get("max", 0)
    if total:
        print(f"KYE           {ticked:>4} / {total}   ({100 * ticked / total:.0f}%)")
    else:
        print("KYE           unavailable")

    # Only the TCC destinations no region covers; the rest of the 330 follow
    # from regions and are not listed by any endpoint. See NomadMania.tcc().
    try:
        tcc = c.tcc()
    except VerificationFailed:
        print("TCC by hand   unavailable")
    else:
        hand = sorted(r["name"] for r in tcc.values() if r["visited"] == 1)
        print(f"TCC by hand   {len(hand):>4} / {len(tcc)}   (the rest of TCC follows from regions)")
        for name in hand:
            print(f"                {name}")

    if args.series:
        s = c.series(args.series)
        print(f"series {args.series:<6} {s.get('score'):>4} / {s.get('max')}   {s.get('title')}")
    else:
        print("series: pass --series <id> for one list (1 = World Capitals, 22 = WHS).")

    print("\ncountries, by the server's stored YES and by recomputing the rule:")
    stored = {r["country_id"]: r for r in c.countries()}
    mine = c.yes_scores()
    tot_stored = sum(r.get("yes_stored", 0) for r in stored.values())
    tot_mine = sum(v["yes"] for v in mine.values())
    print(f"  stored (this is the ranking) {tot_stored}")
    print(f"  recomputed here              {tot_mine}")
    disagree = [v["country"] for cid, v in mine.items()
                if stored.get(cid, {}).get("yes_stored") != v["yes"]]
    if disagree:
        print(f"  {len(disagree)} disagree: {', '.join(sorted(disagree)[:12])}"
              f"{' …' if len(disagree) > 12 else ''}")
        print("  The stored field lags a batch job. Where they differ it is usually right.")
    undated = sorted(v["country"] for v in mine.values() if v["undated"])
    if undated:
        print(f"\n  marked visited but carrying no year "
              f"({len(undated)}): {', '.join(undated)}")
        print("  Each costs 8. Dating one only gains if the real year is recent —")
        print("  use yes_delta() rather than assuming.")
    return 0


def cmd_share(args) -> int:
    """A card of the headline numbers, sized for a story, a square post or a link.

    Read-only on the server side: settings, the country list, the region id
    list, DARE and KYE, and sixteen public map tiles. The writes are PNG files
    and a ``stats.json`` in ``--out``. Nothing is posted anywhere — sharing is
    the user's own act, afterwards, and this command has no way to do it.

    The numbers are the server's, never derived here. The map paints the
    regions the profile already has marked.
    """
    from .. import share as sh

    try:
        import PIL  # noqa: F401
    except ImportError:
        sys.exit("share needs Pillow: pip install 'wanderfill[share]'")

    # The cache only ever supplies the catalogue here (its size, for "of 1,381");
    # every number on the card is read live.
    c = common._client(args, cached=True)
    stats = sh.collect(c, name=args.name)
    if args.anonymous:
        stats.name = ""

    polygons = None
    if not args.no_map:
        try:
            polygons = sh.world_polygons(zoom=args.zoom)
        except ImportError:
            sh.warn("no map: the geo extra is missing (pip install 'wanderfill[geo]')")
        if polygons is not None and not polygons:
            sh.warn("no map: the tile server returned nothing; the card is drawn without it")
            polygons = None

    avatar = None
    if not args.no_avatar and not args.anonymous and stats.avatar:
        avatar = sh.fetch_avatar(stats.avatar)
        if avatar is None:
            sh.warn("avatar not fetched; drawing without it")

    fonts = sh.Fonts(display=args.font, text=args.font_text or args.font)
    sizes = list(sh.SIZES) if args.size == "all" else [args.size]
    written = sh.write_cards(
        stats, Path(args.out), sizes=sizes, theme=args.theme, polygons=polygons,
        avatar=avatar, fonts=fonts, handle=args.handle,
        show_rank=not args.no_rank, show_extras=not args.no_extras,
    )
    print(f"UN {stats.un} / {sh.UN_MEMBERS}   ATLAS {stats.atlas} / {stats.atlas_total}"
          f"   NM {stats.nm} / {stats.nm_total}")
    if stats.rank:
        print(f"rank #{stats.rank} worldwide"
              + (f", #{stats.country_rank} in {stats.country}" if stats.country_rank else ""))
    print(f"fonts: {fonts.describe()}")
    for p in written:
        print(p)
    return 0


def add_state_share(sub) -> None:
    """The subcommands state and share, in the place build_parser gives them."""
    st = sub.add_parser("state", help="read-only: KYE, series and YES as the server has them")
    st.add_argument("--series", type=int, help="one series id, e.g. 1 for World Capitals")
    st.set_defaults(func=cmd_state)

    shr = sub.add_parser(
        "share",
        help="render your UN / ATLAS / NM numbers as an image for stories and posts",
        description=(
            "Draw a card with your three headline counts, your rank and a map of "
            "every region you have marked. Reads the profile, writes PNG files. "
            "It never posts anything."
        ),
    )
    _net_flags(shr)
    shr.add_argument("--out", default="share", help="directory for the images")
    shr.add_argument("--size", choices=("story", "square", "post", "all"), default="story",
                     help="story 1080x1920, square 1080x1080, post 1200x630, or all")
    shr.add_argument("--theme", choices=("night", "paper"), default="night")
    shr.add_argument("--name", help="show this name instead of the one on the profile")
    shr.add_argument("--handle", help="show this under the name instead of the profile URL")
    shr.add_argument("--anonymous", action="store_true", help="no name, no avatar")
    shr.add_argument("--no-avatar", action="store_true")
    shr.add_argument("--no-map", action="store_true", help="skip the tiles; numbers only")
    shr.add_argument("--no-rank", action="store_true", help="leave the rank line off")
    shr.add_argument("--no-extras", action="store_true", help="leave DARE and KYE off")
    shr.add_argument("--zoom", type=int, default=2, help="tile zoom for the map (2 = 16 tiles)")
    shr.add_argument("--font", help="a .ttf/.ttc for the numbers (default: what the OS has)")
    shr.add_argument("--font-text", help="a .ttf/.ttc for the small text")
    shr.add_argument("--quiet", action="store_true")
    shr.set_defaults(func=cmd_share)


def add_whoami_export(sub) -> None:
    """The subcommands whoami and export, in the place build_parser gives them."""
    sub.add_parser("whoami", help="check the token and show the account").set_defaults(
        func=cmd_whoami
    )

    e = sub.add_parser("export", help="read-only dump of the profile")
    e.add_argument("--out", help="write here instead of stdout")
    e.add_argument("--full", action="store_true", help="include every visit record (slow)")
    e.set_defaults(func=cmd_export)
