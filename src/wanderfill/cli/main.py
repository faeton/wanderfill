"""wanderfill command line.

The command set encodes the safety model rather than merely documenting it:

    whoami     confirm the token works and which account it belongs to
    export     read-only dump of the whole profile (also the rollback reference)
    resolve    coordinates -> region ids, with the stale-id repair
    evidence   index the photo library against what you claim — for verification
    sweep      show what each trip-segmentation setting produces
    plan       write a plan file. Never touches the server's state.
    series     series items near your photos, to answer in a conversation (ask,
               answer) or on a page; a plan from the answers, one series each; or a
               plan for one item you name yourself
    trips      stays your photos show, to answer in a conversation (ask, answer) or
               on a page; a plan of trips from the answers
    show       print a plan for a human to read
    apply      execute a plan file, and only a plan file
    share      draw your UN / ATLAS / NM numbers as an image. Reads only.
    history    where was I, and when: visa forms, ESTA, tax days, absences. Reads only.
    delete     undo ONE thing you have named by id: a visit, a trip, a region's
               visits, a DARE mark or a KYE tick
    sync-header  widen ONE trip's dates to span its regions; the server replaces
               the trip to do it, so every id in it changes

There is deliberately no command that computes and writes in one step.

``delete`` is the only way to take something off the profile, and it is deliberately
not a plan op: a plan is something the tool computed, and a deletion must
never be. Every kind takes one id per run, shows what it is about to remove,
does nothing without ``--confirm``, journals the request before sending it, and
reads the server back afterwards rather than trusting ``OK``. ``sync-header`` is
the one exception to it: the server deletes the trip and its visits and creates
the same ones with new ids. It is run with the same discipline and is not a plan
op either.

``evidence`` is the odd one out and deliberately so: it is the only command
whose output is aimed at the user rather than at the server. Everything else
here answers "what should my profile say"; that one answers "and could I prove
it if they asked".
"""

from __future__ import annotations

import argparse
import contextlib
import dataclasses
import datetime as dt
import hashlib
import json
import os
import re
import secrets
import shlex
import sys
import time
from pathlib import Path

from .. import __version__
from ..api.cache import VISITS_MAX_AGE
from ..api.client import MARKS_REGION_FROM, QUALITY, NomadMania, YearOnly, _iso
from ..api.errors import (
    ApiError,
    DriftError,
    JournalCorrupt,
    PlanInvalid,
    VerificationFailed,
    WanderfillError,
)
from ..evidence import (
    MIN_SERIAL_DAYS,
    MIN_SERIAL_SHOTS,
    MIN_SERIAL_SPOTS,
    MIN_SERIAL_SPREAD_KM,
    MIN_SINGLE_DAY_HOURS,
    MIN_SMALL_SPOTS,
    SMALL_REGION_KM,
)
from ..sources.photos_app import CAMERAS, ORIGINS

# A radius in metres would ask for a great many map tiles.
MAX_RADIUS_KM = 20.0
DEFAULT_WORKDIR = Path.home() / ".local" / "share" / "wanderfill"
# Kept here rather than imported so ``--help`` does not load the history module.
TAX_YEAR_CHOICES = (
    "calendar", "uk", "au", "nz", "in", "za", "us", "es", "pt", "de", "fr", "it", "nl",
)


def read_dotenv(path: Path) -> dict[str, str]:
    """Parse a ``.env`` file. Deliberately tiny, deliberately not a dependency.

    Handles the two shapes people actually write — ``NM_TOKEN=x`` and
    ``export NM_TOKEN='x'`` — plus comments and blank lines. It does not do
    interpolation, multi-line values or ``${OTHER}`` expansion: this file holds
    one secret, and a parser with features is a parser with surprises.

    Never raises. A malformed line is skipped, because failing to start over a
    stray character in a file the user cannot see the contents of is a bad
    half-hour.
    """
    out: dict[str, str] = {}
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        # Unreadable, or saved in some other encoding by an editor that meant
        # well. Either way it is not a token, and it is not worth dying over.
        return out
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        if s.startswith("export "):
            s = s[7:].lstrip()
        key, sep, value = s.partition("=")
        if not sep:
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        out[key.strip()] = value
    return out


def find_token() -> tuple[str, str]:
    """The token and where it came from, searched in order of explicitness.

    The environment wins, because an explicitly exported variable is somebody
    saying "this one, now" and a file on disk is not. After that: ``.env`` in
    the working directory, then in the repository root, so running from a
    subdirectory still works.

    The source is returned so the CLI can *say* which one it used. A token
    coming from a file the user forgot they wrote is exactly how the wrong
    account gets written to, and the plan protocol's account check is the last
    line of defence, not the first.
    """
    env = os.environ.get("NM_TOKEN")
    if env:
        return env, "NM_TOKEN in the environment"
    here = Path.cwd()
    for folder in (here, *here.parents):
        candidate = folder / ".env"
        if candidate.exists():
            token = read_dotenv(candidate).get("NM_TOKEN", "")
            if token:
                return token, str(candidate)
        if (folder / ".git").exists():
            break  # do not climb out of the repository looking for secrets
    return "", ""


_CLIENTS: list[NomadMania] = []


def _progress_printer():
    """A ``progress(label, done, total)`` that speaks every ~2 s, and once at the end.

    Line-buffered to stderr so it shows even when stdout is piped somewhere.
    """
    last = {"t": 0.0}
    started = time.monotonic()

    def show(label: str, done: int, total: int) -> None:
        now = time.monotonic()
        if done < total and now - last["t"] < 2.0:
            return
        last["t"] = now
        kb = sum(c.t.traffic.wire_bytes for c in _CLIENTS if hasattr(c.t, "traffic"))
        print(f"  {label} {done}/{total} · {kb / 1024:,.0f} KB · {now - started:.0f}s",
              file=sys.stderr, flush=True)

    return show


def _client(args, *, cached: bool = False) -> NomadMania:
    """The one place clients are made, and so the one place a cache can be attached.

    ``cached=True`` is for commands that only read and only report: ``history``,
    ``evidence`` and ``share``. Anything that plans, applies, checks drift,
    deletes or replaces must see the server, so it never passes it — see api/cache.
    """
    token, source = find_token()
    if not token:
        sys.exit(
            "No token. Open nomadmania.com while logged in, run\n"
            "    localStorage.getItem('token')\n"
            "in the browser console, and put the value in NM_TOKEN — either\n"
            "exported in your shell, or in a .env file next to this repo:\n"
            "    printf \"NM_TOKEN='...'\\n\" > .env && chmod 600 .env\n"
            "Never paste it into an issue, a gist, or a chat with a model."
        )
    if source != "NM_TOKEN in the environment" and not getattr(args, "quiet", False):
        print(f"token from {_shown(source)}", file=sys.stderr)
    cache = None
    if cached:
        from ..api.cache import ReadCache

        cache = ReadCache(Path(getattr(args, "workdir", None) or DEFAULT_WORKDIR) / "cache",
                          refresh=getattr(args, "refresh", False))
    c = NomadMania(token, cache=cache)
    c.t.traffic.verbose = getattr(args, "verbose_net", False)
    c.progress = _progress_printer()
    _CLIENTS.append(c)
    return c


def _resolve_coords(args, catalogue: dict, coords, client: NomadMania | None = None):
    """Coordinates -> :class:`Resolution`, through the shared cache.

    ``evidence`` and ``history`` both resolve a library against the live
    polygons, and both must read and write the cache the same way — a cache
    built at one zoom and read at another mixes two answers silently.
    Uses ``args.cache``, ``args.zoom``, ``args.tolerance`` and
    ``args.no_resolve``.

    A point whose tile could not be read comes back as ``tile_error`` and is not
    saved, so the next run asks again. With ``no_resolve`` a point the cache does
    not know is simply absent; callers must count both as not read.
    """
    from ..geo.resolve import (
        RegionResolver,
        coord_map_params,
        load_coord_map,
        save_coord_map,
        valid_only,
    )

    cache_path = Path(args.cache)
    settings = {"zoom": args.zoom, "tolerance_deg": args.tolerance}
    known = load_coord_map(cache_path) if cache_path.exists() else {}
    was = coord_map_params(cache_path) if cache_path.exists() else {}
    if known and was and was != settings:
        print(
            f"cache was built at {was} and you asked for {settings} — "
            "re-resolving everything rather than mixing two answers",
            file=sys.stderr,
        )
        known = {}
    # A cache outlives catalogues: regions get split and renumbered.
    known = valid_only(known, catalogue)
    if getattr(args, "refresh", False):
        # "Unresolved" may have been decided against a catalogue that was
        # missing the region; --refresh asks the question again.
        known = {k: r for k, r in known.items() if r.region is not None}
    todo = [c_ for c_ in coords if c_ not in known]
    if todo and not args.no_resolve:
        resolver = RegionResolver(catalogue, zoom=args.zoom, tolerance_deg=args.tolerance)
        print(
            f"resolving {len(todo):,} coordinates against the live polygons "
            f"(tiles are cached; the first run is the slow one)...",
            file=sys.stderr,
        )

        def tick(i, total):
            if i % 200 == 0 or i == total:
                print(f"  {i:,}/{total:,}", file=sys.stderr)

        found = resolver.resolve_many(todo, on_progress=tick)
        cache = client.cache if client else None
        if resolver.unknown_ids - (cache.tile_only_ids() if cache else set()):
            if cache and cache.served_catalogue:
                # The cached catalogue predates the tiles. Read it live and ask
                # again, rather than filing real regions as "unresolved".
                cache.drop_catalogue()
                catalogue = client.regions()
                cache.note_tile_only(resolver.unknown_ids - set(catalogue))
                resolver = RegionResolver(catalogue, zoom=args.zoom, tolerance_deg=args.tolerance)
                found = resolver.resolve_many(todo, on_progress=tick)
            else:
                print(f"the tiles carry {len(resolver.unknown_ids)} region ids the live "
                      "catalogue does not; points near them stay unresolved",
                      file=sys.stderr)
                if cache:
                    cache.note_tile_only(resolver.unknown_ids)
        known.update(found)
        save_coord_map(cache_path, known, settings)
        print(f"cache: {cache_path}", file=sys.stderr)
    elif todo:
        print(f"{len(todo):,} coordinates are unresolved and --no-resolve is set", file=sys.stderr)
    return known, catalogue


# ---------------------------------------------------------------- commands


def cmd_whoami(args) -> int:
    """Which account does this token belong to?

    Answered with ``status-quick`` rather than ``status``, because ``status``
    replies ``{result, status, admin}`` and no account id at all. The id is the
    whole question: now that a token can come from a file, "the token works" is
    not the same as "the token is the account you think it is".
    """
    c = _client(args)
    print(json.dumps(c.status_quick(), indent=1, ensure_ascii=False)[:2000])
    return 0


def cmd_export(args) -> int:
    c = _client(args)
    print("reading catalogue and profile state...", file=sys.stderr)
    regions = c.regions()
    visited = sorted(c.visited_region_ids())
    data = {
        "account": c.account_id(),
        "regions_in_catalogue": len(regions),
        "visited_regions": visited,
        "visited_dare": sorted(c.visited_dare_ids()),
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


def cmd_sweep(args) -> int:
    """Show the trip-segmentation trade-off instead of choosing it silently."""
    from ..geo.resolve import load_coord_map
    from ..plan.segment import sweep
    from ..sources.files import load

    track = load(args.track)
    day_regions: dict = {}
    # Reads both cache shapes: the flat "lat,lon" -> id map, and the richer one
    # `evidence` writes. Two commands that disagree about a cache file is a
    # silently empty result, not an error.
    mapping = load_coord_map(args.regions)
    for p in track.points:
        hit = mapping.get(p.key)
        if hit and hit.region:
            day_regions.setdefault(p.date, set()).add(hit.region)
    rows = sweep(day_regions)
    print(f"{'gap':>4} {'cap':>6} {'trips':>7} {'longest':>8} {'max regions':>12}")
    for r in rows:
        print(
            f"{r['gap_days']:>4} {r['cap_days']:>6} {r['trips']:>7} "
            f"{r['longest_days']:>8} {r['most_regions']:>12}"
        )
    print(
        "\nNo setting here is correct. A cap of 30 days is arbitrary and deliberate:\n"
        "without one, a continuously nomadic year becomes a single 465-day 'trip'."
    )
    return 0


def _visit_window(v) -> tuple[dt.date, dt.date] | None:
    """A visit's date range as real dates, widening a bare year to the whole year.

    An undated visit says nothing about when, so it cannot disagree with a photo
    and returns None. A year-only visit says a great deal — it is just imprecise,
    and the honest window is 1 January to 31 December.
    """
    def lo(d):
        return dt.date(d.year, 1, 1) if isinstance(d, YearOnly) else d

    def hi(d):
        return dt.date(d.year, 12, 31) if isinstance(d, YearOnly) else d

    if not v.date_from or not v.date_to:
        return None
    return (lo(v.date_from), hi(v.date_to))


def cmd_evidence(args) -> int:
    """Index the photo library against the profile, for verification day.

    Read-only on both sides: it reads NomadMania to learn what you claim, reads
    the Photos library to learn what you can prove, and writes only local
    files. There is no ``--apply`` because there is nothing to apply.
    """
    import datetime as dt

    from ..evidence import (
        Rules,
        Shot,
        build,
        collect_documents,
        render_applescript,
        render_json,
        render_markdown,
        slug,
    )
    from ..geo.resolve import (
        RegionResolver,
        small_regions,
    )
    from ..sources.photos_app import DEFAULT_LIBRARY, PhotosAppSource

    def when(text: str | None):
        return dt.date.fromisoformat(text) if text else None

    if args.exhibits < 1:
        sys.exit("--exhibits must be at least 1: a dossier with no exhibits proves nothing")

    rules = Rules(
        shots=args.min_shots,
        days=args.min_days,
        spread_km=args.min_spread_km,
        spots=args.min_spots,
        single_day_hours=args.min_hours,
        small_spots=args.min_small_spots,
    )

    c = _client(args, cached=True)
    account = c.account_id()
    print(f"account {account}: reading catalogue and claimed regions...", file=sys.stderr)
    catalogue = c.regions()
    claimed = c.visited_region_ids()

    library = Path(args.library) if args.library else DEFAULT_LIBRARY
    src = PhotosAppSource(library=library, since=when(args.since), until=when(args.until))
    print(f"reading {library}...", file=sys.stderr)
    assets = list(src.assets())
    if not assets:
        sys.exit("no geotagged photos in that library or date range")
    coords = sorted({a.key for a in assets})
    print(f"{len(assets):,} photos, {len(coords):,} distinct coordinates", file=sys.stderr)

    known, catalogue = _resolve_coords(args, catalogue, coords, c)

    shots_by_region: dict[int, list[Shot]] = {}
    unplaced = unread = 0
    for a in assets:
        r = known.get(a.key)
        if r is None or r.region is None:
            unplaced += 1
            # Absent from a --no-resolve run is not open water either.
            unread += r is None or r.unread
            continue
        shots_by_region.setdefault(r.region, []).append(
            Shot(
                asset=a,
                region=r.region,
                near_boundary=not r.confident,
                distance_deg=r.distance_deg,
            )
        )

    visits: dict = {}
    if args.check_dates:
        targets = sorted(r for r in shots_by_region if r in claimed)
        print(f"reading visit dates for {len(targets)} regions...", file=sys.stderr)
        # Live, not cached: this compares dates, and a date moved within a year
        # is exactly what the visit cache cannot see.
        live = c.visits_for_regions(targets)
        for rid in targets:
            # An undated visit says nothing about when, so it cannot disagree
            # with a photo. It is still a visit, and still counts.
            # A year-only visit says "some time in 2013", which as a window is
            # the whole year. Comparing a YearOnly to a date raises TypeError,
            # and dropping it instead would silently report a date conflict for
            # every photo in a year the profile does record.
            visits[rid] = [
                w for w in (_visit_window(v) for v in live[rid]) if w
            ]

    # Which regions are too small to walk a kilometre across? Only regions whose
    # photos are already clustered can possibly need the answer, so this measures
    # a handful of polygons rather than 1,381 of them.
    from ..evidence import diameter_km, gradable

    candidates = {}
    for rid, shots in shots_by_region.items():
        inside = gradable(shots)
        if inside and diameter_km(inside) < rules.spread_km:
            candidates[rid] = (inside[0].asset.lat, inside[0].asset.lon)
    small: set[int] = set()
    tiles_unread = 0
    if candidates and not args.no_resolve:
        print(f"measuring {len(candidates)} tightly-clustered regions...", file=sys.stderr)
        reader = RegionResolver(catalogue, zoom=args.zoom).reader
        small = small_regions(reader, candidates, threshold_km=args.small_region_km)
        tiles_unread = len(reader.failed)
        if tiles_unread:
            print(
                f"  {tiles_unread} map tile{'s' * (tiles_unread != 1)} could not be read; a region "
                "measured across one is graded as not small. Re-running retries them.",
                file=sys.stderr,
            )
        if small:
            print(
                f"  {len(small)} are genuinely too small to cross: "
                + ", ".join(str(catalogue.get(r, {}).get("name", r))[:28] for r in sorted(small)),
                file=sys.stderr,
            )

    documents = collect_documents(args.documents) if args.documents else {}
    if documents:
        print(
            f"indexed {sum(len(v) for v in documents.values())} filed documents "
            f"across {len(documents)} regions",
            file=sys.stderr,
        )

    dossier = build(
        shots_by_region,
        catalogue,
        claimed,
        account=account,
        library=library,
        exhibits=args.exhibits,
        visits=visits,
        documents=documents,
        rules=rules,
        small=small,
        assets_seen=len(assets),
        assets_unplaced=unplaced,
        assets_unread=unread,
        tiles_unread=tiles_unread,
        params={
            "since": args.since, "until": args.until, "zoom": args.zoom,
            "tolerance_deg": args.tolerance, "exhibits": args.exhibits,
            "checked_dates": bool(args.check_dates),
        },
    )

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "index.md").write_text(render_markdown(dossier), encoding="utf-8")
    (out / "evidence.json").write_text(
        json.dumps(render_json(dossier), indent=1, ensure_ascii=False), encoding="utf-8"
    )
    script = out / "export-from-photos.applescript"
    script.write_text(render_applescript(dossier, out / "files"), encoding="utf-8")

    copied = 0
    if args.copy:
        import shutil

        for r in dossier.regions:
            if not r.exhibits:
                continue
            folder = out / "files" / f"{r.region:04d}-{slug(r.name)}"
            for s in r.exhibits:
                origin = s.asset.original_path(library)
                if not origin.exists():
                    continue
                folder.mkdir(parents=True, exist_ok=True)
                dest = folder / f"{s.date.isoformat()}-{s.asset.uuid[:8]}{origin.suffix}"
                if not dest.exists():
                    shutil.copy2(origin, dest)
                copied += 1

    counts = dossier.counts()
    proj = dossier.projection()
    missing = sum(
        1 for r in dossier.regions for s in r.exhibits if not s.asset.on_disk(library)
    )
    print(f"\nwrote {out}/index.md and evidence.json")
    if copied:
        print(f"copied {copied} originals into {out}/files")
    print(
        f"\nclaimed regions {len(dossier.claimed)}: "
        f"{counts['strong']} strong, {counts['serial']} serial, "
        f"{counts['thin']} thin, {counts['none']} with nothing"
    )
    if unread:
        print(
            f"{unread} photo{'s' * (unread != 1)} could not be read against the map and are in "
            "none of these counts. Re-running (without --no-resolve) retries them."
        )
    print(
        f"if they drew {proj['sample']} regions: ~{proj['even']} photo-backed on an "
        f"even draw, ~{proj['weighted']} if it leans to your thinnest half "
        f"(they ask for {proj['needed']})"
    )
    if proj["excluded_date_conflict"]:
        print(
            f"  {proj['excluded_date_conflict']} region(s) excluded from both: "
            "their photos contradict the dates on the profile"
        )
    if dossier.unclaimed_with_evidence:
        print(
            f"{len(dossier.unclaimed_with_evidence)} regions have photos but no visit "
            "on the profile — see the dossier, then plan them properly"
        )
    if missing:
        print(
            f"{missing} exhibits are in iCloud rather than on this disk. "
            f"Run:\n  osascript {script}"
        )
    print(
        "\nThis wrote nothing to NomadMania. Nothing here is a claim — it is an "
        "index of what you can already back up."
    )
    return 0


def cmd_history(args) -> int:
    """Where was I, and when — for a visa form, ESTA, a tax year, or plain recall.

    Read-only on NomadMania: the country list, the region catalogue and flags,
    and every visit record (standalone and trip-owned). Reads the Photos
    library and/or a track file locally. Writes ``history-<query>.md``,
    ``.csv`` and ``.json`` into ``--out`` and nothing else, anywhere.

    The output is a dated movement history. It stays on this machine; the
    person copies from it into the form themselves.
    """
    from .. import history as hi
    from ..countries import (
        UNMAPPED,
        GroupError,
        UnmappedCountries,
        build_country_map,
        groups_used,
    )
    from ..countries import parse_groups as groups

    today = dt.date.today()
    q = args.query
    try:
        include = groups(args.countries) if getattr(args, "countries", None) else None
        exclude = groups(args.exclude) if getattr(args, "exclude", None) else set()
        home = groups(args.home) if getattr(args, "home", None) else None
        since = hi.parse_when(getattr(args, "since", None), today)
        until = hi.parse_when(getattr(args, "until", None), today, end=True) or today
        if q == "where":
            since, until = hi.parse_period(args.period, today)
    except (GroupError, ValueError) as exc:
        sys.exit(f"history: {exc}")
    if q == "check" and not include:
        sys.exit("history check: --countries is required, e.g. --countries vwp-restricted")
    if since and since > until:
        sys.exit(f"history: the window starts ({since}) after it ends ({until})")

    if args.cached is None:
        # Recall can tolerate a stale record; a form cannot. See AGENTS.md §6c.
        args.cached = q == "where"
    c = _client(args, cached=True)
    print("reading the country list and region catalogue...", file=sys.stderr)
    catalogue = c.regions()
    flags = c.region_years()
    rows = {rid: {**catalogue.get(rid, {}), **flags.get(rid, {})} for rid in {*catalogue, *flags}}
    try:
        cmap = build_country_map(c.countries(), rows)
    except UnmappedCountries as exc:
        sys.exit(f"history: {exc}")

    points: list[hi.Point] = []
    if not args.no_photos:
        from ..sources.photos_app import DEFAULT_LIBRARY, PhotosAppSource

        library = Path(args.library) if args.library else DEFAULT_LIBRARY
        if library.exists():
            print(f"reading {library}...", file=sys.stderr)
            for a in PhotosAppSource(library=library).assets():
                points.append(hi.Point(a.date, a.lat, a.lon, None, "photos", a.uuid, a.taken))
        elif args.library:
            sys.exit(f"history: no Photos library at {library}")
    if args.track:
        from ..sources.files import load

        for i, p_ in enumerate(load(args.track).points):
            points.append(hi.Point(p_.date, p_.lat, p_.lon, None, "track", f"track:{i}"))

    if points:
        coords = sorted({(round(p_.lat, 3), round(p_.lon, 3)) for p_ in points})
        print(f"{len(points):,} points, {len(coords):,} distinct coordinates", file=sys.stderr)
        was = catalogue
        known, catalogue = _resolve_coords(args, catalogue, coords, c)
        if catalogue is not was:
            # Re-read because the tiles showed it was stale: the country map
            # must know the new regions too, or they print as unmapped.
            rows = {rid: {**catalogue.get(rid, {}), **flags.get(rid, {})}
                    for rid in {*catalogue, *flags}}
            try:
                cmap = build_country_map(c.countries(), rows)
            except UnmappedCountries as exc:
                sys.exit(f"history: {exc}")

        def placed(p_):
            r = known.get((round(p_.lat, 3), round(p_.lon, 3)))
            # Absent from a --no-resolve run is not open water either.
            region, unread = (None, True) if r is None else (r.region, r.unread)
            return hi.Point(p_.date, p_.lat, p_.lon, region, p_.source, p_.ref, p_.at, unread)

        points = [placed(p_) for p_ in points]

    visits = []
    if not args.no_profile:
        # Every region with a visit — not only the ones that count as visited:
        # a transit (quality 1) is stored but leaves its region off that list,
        # and a visa form asks about transits too.
        claimed = sorted({*c.visited_region_ids(),
                          *(r for r, row in flags.items() if row.get("no_of_visits"))})
        # Every one of them, whatever the window. Neither a region's summary
        # years nor a margin around the window can say a region is irrelevant:
        # an undated visit hides behind dated ones, and a "lived here" can span
        # years. Speed comes from the cache and from parallel reads instead.
        print(f"reading visit records for {len(claimed)} regions...", file=sys.stderr)
        before = len(c.cache.notes) if c.cache else 0
        # The visit cache only when asked for, or for plain "where was I" —
        # see the --cached help. A form answer reads every record live.
        use = c.cache is not None and args.cached
        for vs in c.visits_for_regions(
            claimed, summaries=flags if use else None, account=c.account_id() if use else None
        ).values():
            visits.extend(vs)
        from_cache = c.cache.notes[before:] if c.cache else []

    if not points and not visits:
        sys.exit("history: no sources — give --track, a Photos library, or drop --no-profile")

    ledger = hi.build_ledger(points, visits, cmap, bridge=args.bridge, fast_kmh=args.fast_kmh)
    territories = args.territories or hi.DEFAULT_TERRITORIES.get(q, "separate")

    if q == "absences" and not home:
        homes = {cmap.place(r).iso for r in c.home_regions()} - {UNMAPPED}
        if not homes:
            sys.exit("history absences: give --home; the profile has no homebase set")
        home = homes
        print(f"home from your NomadMania homebase: {', '.join(sorted(home))}", file=sys.stderr)

    used = groups_used(getattr(args, "countries", None)) + groups_used(
        getattr(args, "exclude", None)) + groups_used(getattr(args, "home", None))
    hdr = hi.header(
        ledger, command="wanderfill " + " ".join(getattr(args, "argv", None) or ["history", q]),
        since=since, until=until, territories=territories,
        groups=hi.describe_groups(dict.fromkeys(used)), today=today,
    )
    if not args.no_profile and from_cache:
        # In the report, not only on stderr: whoever copies from this file into
        # a form has to see it. The cache cannot see a date moved within a year.
        hdr["profile visits"] = (
            f"{from_cache[-1]}, each at most {VISITS_MAX_AGE.days} days old. A visit "
            "edited on the website since then shows here only if the edit changed the "
            "region's visit count, first or last year, or best quality — re-run with "
            "--refresh before copying anything into a form."
        )
    if q == "days":
        start = None
        if args.tax_year_start:
            m, d = (int(x) for x in args.tax_year_start.split("-"))
            start = (m, d)
        report = hi.query_days(
            ledger, year=args.year or today.year, scheme=args.tax_year, start=start,
            territories=territories, today=today, hdr=hdr,
        )
    elif q == "absences":
        report = hi.query_absences(
            ledger, home=home, since=since or hi.parse_when("5y", today), until=until,
            territories=territories, hdr=hdr,
        )
    elif q == "check":
        report = hi.query_check(
            ledger, countries=include, exclude=exclude, since=since, until=until,
            territories=territories, hdr=hdr,
        )
    elif q == "where":
        report = hi.query_where(
            ledger, since=since, until=until, by=args.by, territories=territories, hdr=hdr,
        )
    else:
        report = hi.query_trips(
            ledger, since=since, until=until, include=include, exclude=exclude,
            first=getattr(args, "first", False), territories=territories, hdr=hdr,
            title="every trip" if q == "list" else "trips",
        )

    if incomplete := hi.unread_note(ledger):
        report.notes.insert(0, incomplete)  # the CSV carries notes and no header

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    stem = out / f"history-{q}"
    stem.with_suffix(".md").write_text(hi.render_markdown(report), encoding="utf-8")
    stem.with_suffix(".csv").write_text(hi.render_csv(report), encoding="utf-8")
    stem.with_suffix(".json").write_text(
        json.dumps(hi.render_json(report), indent=1, ensure_ascii=False, default=str),
        encoding="utf-8",
    )
    print(f"sources: {ledger.coverage_text()}")
    print(hi.render_text(report))
    print(f"\nwrote {stem}.md, .csv and .json")
    print(
        "This wrote nothing to NomadMania. It is a draft for you to check and copy — "
        "it does not decide what a form counts as a visit."
    )
    return 0


def cmd_show(args) -> int:
    from ..plan.model import Plan, one_line, validate

    # Names are the server's and words the owner's; neither may drive the terminal.
    plan = Plan.load(args.plan)
    print(one_line(f"plan for account {plan.account}, made {plan.created}"))
    print(one_line(f"tool {plan.tool}, schema {plan.schema}"))
    if plan.params:
        print(f"params: {json.dumps(plan.params)}")
    print("\ncounts by kind and bucket:")
    for k, v in sorted(plan.counts().items()):
        print(f"  {one_line(k):28} {v:>5}")
    print(f"\n{len(plan.to_apply())} op(s) are in the apply bucket and would execute.")
    if args.verbose:
        # Everything a human needs to approve the write, not just its label.
        # Reviewing a plan from a summary that hides the dates, the visit id and
        # the quality is not review; it is assent.
        for op in plan.ops[: args.limit]:
            print("\n" + one_line(f"  [{op.bucket}] {op.kind}  {op.label}"))
            bits = []
            if op.region is not None:
                bits.append(f"region={op.region}")
            if op.visit_id is not None:
                bits.append(f"visit={op.visit_id}")
            if op.series is not None:
                bits.append(f"series={op.series}")
            if op.item is not None:
                bits.append(f"item={op.item}")
            if op.date_from or op.date_to:
                bits.append(f"dates={op.date_from}..{op.date_to}")
            if op.quality is not None:
                bits.append(f"quality={op.quality}")
            if op.allow_vaguer:
                bits.append("ALLOW_VAGUER — this may erase precision")
            if op.regions:
                if isinstance(op.regions, list):
                    bits.append(f"{len(op.regions)} trip region(s): "
                                + ",".join(str(r.get('id') if isinstance(r, dict) else r)
                                           for r in op.regions))
                else:  # not a plan the tool wrote; the problems below say so
                    bits.append(f"regions={op.regions!r}")
            print(one_line(f"      {'  '.join(bits)}"))
            print(one_line(f"      confidence {op.confidence}  |  {op.method}"))
            for e in op.evidence if isinstance(op.evidence, list) else [op.evidence]:
                print(one_line(f"        - {e}"))
            for p in op.proof if isinstance(op.proof, list) else [op.proof]:
                typed = isinstance(p, dict) and {"kind", "detail"} <= p.keys()
                print(one_line(f"        - proof {p['kind']}: {p['detail']}" if typed
                               else f"        - proof {p}"))
        if hidden := len(plan.ops) - len(plan.ops[: args.limit]):
            print(f"\n{hidden} more op(s) are not shown; --limit {len(plan.ops)} shows them all.")
    elif plan.ops:
        print("Run with -v to see dates, ids, quality and the evidence behind each op.")
    if problems := validate(plan):
        print(f"\nINVALID, and apply would refuse it ({len(problems)} problem(s)):")
        for p in problems:
            print(f"  ✗ {p}")
    return 0


def cmd_check(args) -> int:
    """Read-only: does this plan still match the profile it was built against?"""
    from ..plan.apply import (
        CLOSE_BY_HAND,
        GONE_IS_NOT_DONE,
        NOT_IN_THE_SERIES,
        OLD_KEY_IS_NOT_KNOWN,
        Journal,
        describe_open,
        doubles,
        gone,
        open_entries,
        tick_lists,
        tick_of,
        trips_under_old_keys,
    )
    from ..plan.model import Plan, basis_of, fingerprint, regions_touched, validate

    plan = Plan.load(args.plan)
    if bad := validate(plan):
        # The account, drift and journal checks read the ops' ids, which a plan
        # like this may not have; and apply refuses it before any of them.
        print("BLOCKERS:")
        for p in bad:
            print(f"  ✗ {p}")
        print("\nAccount, drift and journal were not checked: the plan is not valid. "
              "This wrote nothing.")
        return 1

    c = _client(args)
    ops = plan.to_apply()
    problems = []
    hints = []  # what to do about them, said once

    live = c.account_id()
    print(f"account: plan {plan.account}, logged in as {live}"
          f"{'  ✓' if live == plan.account else '  ✗ MISMATCH'}")
    if live != plan.account:
        problems.append("account mismatch")

    regions = sorted(regions_touched(ops))
    snap = None
    try:
        snap = c.snapshot(regions, tcc=any(o.kind == "mark_tcc" for o in ops))
    except WanderfillError as exc:
        problems.append(f"the profile cannot be read, so drift was not checked: {exc}")
    expected = plan.basis.get("fingerprint")
    if not expected:
        problems.append("no basis fingerprint — apply will refuse this plan")
    elif snap is not None:
        now = fingerprint(basis_of(snap, regions))
        same = now == expected
        print(f"drift:   {'unchanged since planning  ✓' if same else 'STATE HAS MOVED  ✗'}")
        if not same:
            problems.append("live state drifted; re-plan")

    workdir = Path(args.workdir)
    journal = Journal(workdir / f"journal-{plan.account}-{fingerprint(plan.basis)[:12]}.ndjson")
    try:
        stuck = open_entries((workdir, DEFAULT_WORKDIR), plan.account)
        if stuck:
            problems += describe_open(stuck)
            hints.append(CLOSE_BY_HAND)
        done = journal.done_keys()
        if old := trips_under_old_keys(journal, plan):
            problems += old
            hints.append(OLD_KEY_IS_NOT_KNOWN)
        unread = False
    except (JournalCorrupt, DriftError) as exc:
        problems.append(str(exc))
        done = set()
        unread = True
    if skipped := sum(op.key in done for op in ops):
        print(f"journal: {skipped} op(s) already applied and would be skipped")

    to_send = [op for op in ops if op.key not in done]
    ticks = {t for op in to_send if (t := tick_of(op))}
    left = [op for op in to_send if tick_of(op) is None]
    if snap is None:
        unread = unread or bool(ticks)
    else:
        problems += doubles(snap, to_send)
        try:
            ticked, missing = tick_lists(c, ops, snap, done)
        except WanderfillError as exc:
            problems.append(f"a list this plan ticks cannot be read: {exc}")
            unread = True
        else:
            if missing:
                problems += missing
                hints.append(NOT_IN_THE_SERIES)
            if lost := gone(snap, ticked, [op for op in ops if op.key in done], journal.path):
                problems += lost
                hints.append(GONE_IS_NOT_DONE)
            ticks = {(where, n) for where, n in ticks if n not in ticked[where]}
            # One tick spelled two ways is sent once; the second finds it ticked.
            if have := len(to_send) - len(left) - len(ticks):
                print(f"ticks:   {have} op(s) already ticked and would be skipped")

    print(f"\nLeft to send: {'at most ' * unread}{len(left) + len(ticks)} of {len(ops)} op(s), "
          f"in {len(regions_touched(left))} region(s).")
    if problems:
        print("\nBLOCKERS:")
        for p in problems:
            print(f"  ✗ {p}")
        for h in hints:
            print(f"  {h}")
        return 1
    print("No blockers. This wrote nothing.")
    return 0


def _photo_library(args, *, unplaced: bool = False) -> tuple[Path, list, list]:
    """Every photo in the Photos library, read once, whatever its date and its origin.

    Those that have a location, and with ``unplaced`` those that have none. The photo before
    `--since` says whether the first one after it had just landed, and another origin's
    photos are counted. A library that does not record the origins is refused.
    """
    import sqlite3

    from ..sources.photos_app import DEFAULT_LIBRARY, PhotosAppSource

    library = Path(args.library) if args.library else DEFAULT_LIBRARY
    if not library.exists():
        raise WanderfillError(f"there is no Photos library at {_shown(library)}")
    src = PhotosAppSource(library=library)
    print(f"reading {_shown(library)}...", file=sys.stderr)
    try:
        assets = list(src.assets())
        others = list(src.without_location()) if unplaced else []
    except (OSError, sqlite3.Error, ValueError, OverflowError) as exc:
        raise WanderfillError(f"{_shown(library)} cannot be read: {_shown(exc)}") from None
    off = getattr(args, "no_capture_source", False)
    _print_capture_source(assets, off=off)
    if off:
        assets = [dataclasses.replace(a, captured=False) for a in assets]
        others = [dataclasses.replace(p, origin="unknown", by_capture=False)
                  if p.by_capture else p for p in others]
    if not src.records_origin:
        raise WanderfillError(
            f"{_shown(library)} records neither which app imported a photo nor which camera "
            "took it, so it cannot say "
            "which are from your own camera. Nothing was written."
        )
    return library, assets, others


def _print_glasses(assets, origins, hint: str) -> None:
    """How many photos and videos of glasses there are, by model, and whether they count.

    Read it out: the models are as the app wrote them, and a pair that was not the owner's
    is theirs to see. With them counted, each is held against the phone's own camera.
    """
    from collections import Counter

    seen = Counter((a.camera or "model not recorded") for a in assets if a.origin == "glasses")
    if not seen:
        return
    how = ("counted, each held against your camera" if "glasses" in origins
           else f"not counted; {hint} counts them")
    print(f"glasses: {sum(seen.values())} photo(s) and video(s) with a place, {how}",
          file=sys.stderr)
    for name, n in seen.most_common():
        print(f"  {_shown(name)} {n}", file=sys.stderr)


def _print_capture_source(assets, *, off: bool) -> None:
    """Which camera models count as yours only because the library says a camera of this account.

    Read it: a model that was not yours in that year is another person's device on the
    same iCloud account, and ``--no-capture-source`` takes all of them out.
    """
    from ..sources.photos_app import by_capture_source

    table = by_capture_source(assets)
    if not table:
        return
    total = sum(sum(m.values()) for m in table.values())
    if off:
        print(f"capture source off: {total} photo(s) with no app recorded are not counted as "
              "your camera", file=sys.stderr)
        return
    print(f"your camera by capture source only (no app recorded): {total} photo(s). "
          "Check that every model was yours that year; if one was not, run again with "
          "--no-capture-source", file=sys.stderr)
    for year in sorted(table):
        models = ", ".join(f"{name} {n}" for name, n in
                           sorted(table[year].items(), key=lambda kv: -kv[1]))
        print(f"  {year}: {models}", file=sys.stderr)


def _shown(value: object) -> str:
    """A path, a name or an error as the terminal gets it: one line, and none of it an order."""
    from ..plan.model import one_line

    return one_line(str(value).encode("utf-8", "replace").decode("utf-8"))


@contextlib.contextmanager
def _map_errors():
    """What reading map tiles can raise, as an error in plain words."""
    try:
        yield
    except ImportError as exc:
        raise WanderfillError(f"map tiles need the geo extra: pip install 'wanderfill[geo]' ({exc})"
                              ) from None
    except OSError as exc:
        raise WanderfillError(f"the map tile cache cannot be used: {exc}") from None


@contextlib.contextmanager
def _exit_two():
    """Any error of a review is 2: 1 is for the files that its ``plan`` is given."""
    try:
        yield
    except PlanInvalid as exc:
        raise WanderfillError(str(exc)) from None


def _check_dates(args) -> None:
    if args.until and args.until < args.since:
        raise WanderfillError(f"--until {args.until} is before --since {args.since}")


def _now() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")


def cmd_series_review(args) -> int:
    """Write the page of questions and its list. Reads only; see :mod:`wanderfill.plan.review`.

    Exits 3 if a map tile could not be read: the two files are there, and the list in
    them is not complete. Any error is 2, and leaves no file.
    """
    with _exit_two():
        return _series_review(args)


def _series_review(args) -> int:
    from ..geo.tiles import TileReader
    from ..plan.review import (
        RADIUS_KM,
        SKIP_SERIES,
        Manifest,
        count_skipped,
        default_speeds,
        find_candidates,
        grade_by_origin,
        harvest,
        left_out,
        load_spans,
        read_series,
        recall,
        render_page,
    )

    _check_dates(args)
    for n in args.series or ():
        if n in SKIP_SERIES:
            raise WanderfillError(f"series {n} is one of those that are never offered")
        if n <= 0:
            raise WanderfillError(f"{n} is not the id of a series")
    spans = load_spans(args.spans) if args.spans else []
    origins = sorted(set(args.origin or ["own-camera"]))
    radius = RADIUS_KM if args.radius is None else args.radius
    radii = sorted({r for r in (0.2, 0.5, 1.0, 2.0) if r < radius} | {radius})
    speeds = default_speeds()

    c = _client(args)  # no cache: what is ticked has to be what is ticked now

    _, assets, _ = _photo_library(args)
    _print_glasses(assets, origins, "--origin own-camera --origin glasses")
    shots, other = grade_by_origin(
        assets, spans, origins, since=args.since, until=args.until, **speeds)

    tiles = 0
    show = _progress_printer()

    def on_tile(done: int, total: int) -> None:
        nonlocal tiles
        tiles = total
        show("map tiles", done, total)

    with _map_errors():
        objects, unread = harvest(shots, TileReader(), radius_km=radius, on_progress=on_tile)

    # The map has objects of 0 and -2 too, and neither is a series to read.
    objects = {key: o for key, o in objects.items() if key[0] > 0}
    there = {series for series, _ in objects}
    wanted = sorted(set(args.series) if args.series else there - SKIP_SERIES)
    skipped = [] if args.series else sorted(there & SKIP_SERIES)
    account = c.account_id()
    catalogue, ticked = {}, {}
    for n, series in enumerate(wanted, 1):
        catalogue[series], ticked[series] = read_series(c, series)
        show("series", n, len(wanted) + len(skipped))
    of_skipped = {series: c.series_ticked(series) for series in skipped}

    rows = recall(shots, objects, ticked, radii, catalogue=catalogue)
    for series, row in rows.items():
        row["name"] = catalogue[series].name
    coverage = {"tiles_read": tiles - unread, "tiles_unread": unread, "recall": rows}
    if not args.series:
        coverage["skipped"] = count_skipped(shots, objects, of_skipped, radius_km=radius)
    manifest = Manifest(
        account=account,
        created=_now(),
        params={"since": args.since, "until": args.until, "radius_km": radius,
                "origins": origins, "skip": sorted(SKIP_SERIES), "speeds": speeds},
        coverage=coverage,
        left_out=left_out(shots) | {"other_origin": other},
        candidates=find_candidates(shots, objects, catalogue, ticked, radius_km=radius),
    )
    paths = _write_pair(Path(args.out), "review", manifest, render_page(manifest))
    _print_review(manifest, sum(s.kind == "ground" and s.use != "none" for s in shots))
    _print_paths(paths)
    print("\nNothing was sent. Answer it yourself: in a conversation, where `series ask` prints "
          "the questions and `series answer` keeps your replies, or on the page.")
    return 3 if unread else 0


def _print_paths(paths: tuple[Path, Path]) -> None:
    print("\nthe page, if you would rather answer in a browser, and the list it was made from:")
    for path in paths:
        print(f"  {_shown(path)}")


def _write_pair(out: Path, what: str, made, html: str) -> tuple[Path, Path]:
    """The page and the list, named by the list's hash, so that no other list is replaced."""
    name = f"{what}-{made.sha256[:12]}"
    page, stored = out / f"{name}.html", out / f"{name}.json"
    text = made.to_json()
    try:
        out.mkdir(mode=0o700, parents=True, exist_ok=True)
        for path in (page, stored):
            if path.is_symlink():
                raise WanderfillError(
                    f"{_shown(path)} is a symbolic link; nothing is written through one")
        if stored.exists():
            try:
                same = type(made).load(stored).sha256 == made.sha256
            except PlanInvalid:
                same = False
            if not same:
                raise WanderfillError(
                    f"{_shown(stored)} is there and is not this list; move it away")
        written: list[tuple[Path, tuple[int, int]]] = []
        try:
            for path, content in ((stored, text), (page, html)):
                new = not os.path.lexists(path)
                _write_private(path, content, *[written] * new)
        except BaseException:  # half of a list is none
            for path, ours in written:
                if _file_id(path) == ours:
                    path.unlink(missing_ok=True)
            raise
    except OSError as exc:
        raise WanderfillError(f"{_shown(out)} cannot be written: {_shown(exc)}") from None
    return page, stored


def _file_id(path: Path) -> tuple[int, int] | None:
    with contextlib.suppress(OSError):
        st = path.lstat()
        return st.st_dev, st.st_ino
    return None


def _write_private(
    path: Path, text: str, owned: list[tuple[Path, tuple[int, int]]] | None = None
) -> None:
    """Replace ``path`` whole, by a file nobody else can read.

    Before anything is at ``path``, ``owned`` says which file it will be. An interrupt may
    come at any moment, and whoever cleans up must not have to guess whose it is.
    """
    tmp = path.with_name(f".{path.name}.{os.getpid()}.part")
    try:
        _write_part(tmp, text)
        if owned is not None and (ours := _file_id(tmp)):
            owned.append((path, ours))
        tmp.replace(path)
    except FileExistsError:  # not ours to remove
        raise
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise


def _write_new(path: Path, text: str) -> None:
    """Make ``path``, whole and private, or raise :class:`FileExistsError` if anything is there.

    A hard link is made only if the name is free, and the file it names is complete: a run
    that is killed leaves a ``.part``, and never half a file that the next would not replace.
    """
    tmp = path.with_name(f".{secrets.token_hex(8)}.part")
    _write_part(tmp, text)
    try:
        os.link(tmp, path)
    finally:
        with contextlib.suppress(OSError):  # whichever way that went, it is settled
            tmp.unlink(missing_ok=True)


def _write_part(path: Path, text: str) -> None:
    """Write a file that is nothing yet, private, where nothing was."""
    data = text.encode("utf-8")
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
    except BaseException:
        path.unlink(missing_ok=True)
        raise


def _print_review(m, ground: int) -> None:
    """Counts. No item is named here; the ticked airports with no photo near are on the page."""
    from ..plan.review import shown
    from ..plan.series import AIRPORT_SERIES

    p = m.params
    print(f"account {m.account}: photos from {p['since']} to {p['until'] or 'the newest one'}, "
          f"{', '.join(p['origins'])}")
    print(f"{ground:,} photo(s) on the ground" if ground else
          "No photo on the ground is left, so nothing is offered.")
    print("\nleft out:")
    for name, why in (
        ("fast", "at travel speed"), ("conflict", "beside an impossible jump"),
        ("no_utc", "with no absolute time"), ("after_until", "after --until"),
        ("span_none", "in a span of use none"),
        ("span_airports", "in a layover span, used for airports only"),
        ("other_origin", "from another origin than asked for"),
        ("against_camera", AGAINST_CAMERA),
    ):
        if name in m.left_out:
            print(f"  {m.left_out[name]:>7,}  {why}")
    for series, n in m.coverage.get("skipped", {}).items():
        print(f"  {n:>7,}  thing(s) of series {series} near your photos, never offered")

    rows = m.coverage["recall"]
    if rows:
        radii = sorted({r for row in rows.values() for r in row["found"]}, key=float)
        print("\nof what is ticked already, how much these photos find (what the list will miss,"
              "\nnot how often it is right), and how many are offered:")
        print(f"  {'series':<34}{'ticked':>7}{'on map':>7}"
              + "".join(f"{f'{float(r):g} km':>8}" for r in radii) + f"{'no photo':>10}"
              + f"{'offered':>9}")
        for series, row in sorted(
            rows.items(), key=lambda e: (int(e[0]) not in AIRPORT_SERIES, int(e[0]))
        ):
            offered = sum(c.series == int(series) for c in m.candidates)
            title = f"{series} {shown(row['name'])}"
            print(f"  {title[:32]:<34}{row['ticked']:>7}{row['located']:>7}"
                  + "".join(f"{row['found'][r]:>8}" for r in radii)
                  + f"{len(row['no_photo']):>10}{offered:>9}")
        for series in AIRPORT_SERIES:
            row = rows.get(str(series))
            if row and row["no_photo"]:
                n = len(row["no_photo"])
                print(f"\n{n} ticked airport{'' if n == 1 else 's'} with no photo near, so the "
                      "airports on this list are not complete; "
                      f"{'it is' if n == 1 else 'they are'} named on the page.")
        print("\noffered, by distance to the nearest photo:")
        for r in radii:
            print(f"  within {float(r):g} km: {sum(c.km <= float(r) for c in m.candidates):,}")
    read, unread = m.coverage["tiles_read"], m.coverage["tiles_unread"]
    print(f"\nmap tiles: {read:,} read, {unread:,} not read")
    if unread:
        print("This list is incomplete: things near your photos there may be missing from it. "
              "Run it again.")


def cmd_series_plan(args) -> int:
    """The plan for one series, from a list and its answers. Writes one file, or none."""
    from ..plan.review import (
        Manifest,
        plan_for_series,
        read_answers_said,
        shown,
        yes_items,
    )

    path = _new_plan_path(args, f"plan-series-{args.series}.json")
    manifest = Manifest.load(args.manifest)
    answers, sha256, said = read_answers_said(args.answers, manifest)
    c = _client(args)
    plan = plan_for_series(manifest, answers, args.series, c, answers_sha256=sha256,
                           said=said)
    planned = {op.item for op in plan.ops}
    for item in yes_items(manifest, answers, args.series):
        if item.item not in planned:
            print(f"already ticked, left out: {shown(item.name, '(no name)')} ({item.item})")
    if manifest.coverage["tiles_unread"]:
        print(f"The list was incomplete: {manifest.coverage['tiles_unread']} map tile(s) could "
              "not be read when it was made.")
    if not plan.ops:
        print(f"Nothing in series {args.series} is left to tick. No plan was written.")
        return 0
    return _write_series_plan(path, plan, args.series)


def cmd_series_ask(args) -> int:
    """The items that still take an answer, for a conversation. Writes nothing."""
    from ..plan.model import one_line
    from ..plan.review import Manifest, read_answers
    from ..plan.series_ask import questions

    manifest = Manifest.load(args.manifest)
    answers = read_answers(args.answers, manifest)[0] if args.answers else None
    q = questions(manifest, answers, args.series)
    if args.json:
        print(json.dumps(q, ensure_ascii=False, indent=1))
        return 3 if not q["complete"] else 0
    n = sum(len(s["items"]) for s in q["series"])
    print(f"list {manifest.sha256[:12]}, account {manifest.account}: {_n(n, 'item')} to "
          f"answer, within {q['radius_km']:g} km of a photo of yours"
          + (f"; {q['answered']} answered already" if q["answered"] else ""))
    if manifest.coverage["tiles_unread"]:
        print("This list is incomplete: map tiles could not be read when it was made. Run "
              "`series review` again before asking.")
    print("Each item takes y (I was there), n (I was not there) or q (I don't remember). "
          "Blank is no answer. A photo near is not a yes.")
    for s in q["series"]:
        print(one_line(f"\nseries {s['series']}: {s['name']}"))
        for i in s["items"]:
            marks = f"; {', '.join(i['marks'])}" if i["marks"] else ""
            fast = f"; {i['fast_near']} at speed near" if i["fast_near"] else ""
            print(one_line(f"  [{i['id']}] {i['name']}: {i['km']:.2f} km, {i['at']}, "
                           f"{_n(i['photos'], 'photo')} on {_n(i['days'], 'day')}{fast}{marks}"))
    return 3 if not q["complete"] else 0


def cmd_series_answer(args) -> int:
    """Write the owner's answers from a conversation into a series answers file."""
    from ..plan.review import Manifest
    from ..plan.series_ask import record
    from ..plan.trip_ask import pairs

    manifest = Manifest.load(args.manifest)
    items = pairs(args.item, "y, n or q")
    got = record(args.answers, manifest, args.said, items, replace=args.replace)
    print(f"{args.answers}: {_n(len(got), 'item')} answered; nothing was sent")
    return 0


def cmd_series_named(args) -> int:
    """The plan for one item the owner named, in their own words. Writes one file, or none."""
    from ..plan.review import plan_for_named, shown

    path = _new_plan_path(args, f"plan-series-{args.series}.json")
    plan = plan_for_named(args.series, args.name, args.said, _client(args))
    if not plan.ops:
        print(f"{shown(args.name)} is already ticked in series {args.series}. "
              "No plan was written.")
        return 0
    return _write_series_plan(path, plan, args.series)


def _new_plan_path(args, default: str) -> Path:
    """Where the plan goes. Never where something is, a dangling link included."""
    path = Path(args.plan or default)
    if os.path.lexists(path):
        raise WanderfillError(
            f"{_shown(path)} exists and is not replaced; name another with --plan")
    return path


def _write_series_plan(path: Path, plan, series: int) -> int:
    _write_plan(path, plan, f"{len(plan.ops)} tick(s) in series {series}")
    print("one series; read it with `show -v`, then `check`")
    return 0


def _write_plan(path: Path, plan, what: str) -> None:
    try:
        _write_new(path, plan.to_json())
    except OSError as exc:  # also if something came to be there meanwhile
        raise WanderfillError(
            f"{_shown(path)} cannot be written: {_shown(exc.strerror or exc)}") from None
    print(f"{_shown(path)}: {what} for account {plan.account}. Nothing was sent.")


AGAINST_CAMERA = "of your glasses, where your phone's camera was not at the time"
RUN_ID = re.compile(r"\b\d+:\d{4}-\d\d-\d\d:\d{4}-\d\d-\d\d\b")
TRIP_LEFT_OUT = {  # in the page's words
    "other_origin": "from another camera or another app, which were not used",
    "no_place": "with no coordinate, so that a day with one is not a day with no photo",
    "no_utc": "with no absolute time",
    "span_none": "in a stretch you said not to use",
    "conflict": "beside an impossible jump",
    "against_camera": AGAINST_CAMERA,
    "fast": "taken at travel speed",
    "span_airports": "in a layover you named",
    "unread": "where the map could not be read",
    "stale": "in a region that is not in the list of regions",
    "nowhere": "with no land near",
    "nearest": "beside a region and not in it",
    "edge": "near the edge of a region, or of what could be read",
    "clock": "with no clock, or one that cannot be the local one",
}


class _Tiles:
    """A tile reader that remembers which tiles were asked for, and which ever failed.

    A tile that comes at the second asking leaves the photo that asked first unplaced.
    """

    def __init__(self, reader):
        self.reader, self.failed = reader, reader.failed
        self.asked: set[tuple] = set()
        self.unread: set[tuple] = set()

    def shapes(self, layer: str, z: int, x: int, y: int) -> list:
        out, key = self.reader.shapes(layer, z, x, y), (layer, z, x, y)
        if 0 <= x < 2**z and 0 <= y < 2**z:
            self.asked.add(key)
            if key in self.failed:
                self.unread.add(key)
        return out


def cmd_trips_review(args) -> int:
    """Write the page of runs and its list. Reads only; see :mod:`wanderfill.plan.trips`.

    Exits 3 if something could not be read: a map tile, a photo's place, a row of a track.
    The two files are there, and the list in them is not complete. Any error is 2, and
    leaves no file.
    """
    with _exit_two():
        return _trips_review(args)


def _trips_review(args) -> int:
    from ..geo.resolve import RegionResolver
    from ..geo.tiles import TileReader
    from ..plan.review import default_speeds, grade_by_origin, load_spans
    from ..plan.trip_list import build_list, home_ranges, left_out, render_page
    from ..plan.trip_plan import trips_listed, visits_in
    from ..plan.trips import (
        SWEEP_GAPS,
        ZOOM,
        against_camera_in,
        boundaries,
        find_runs,
        judge,
        observe,
        region_resolver,
        regions_to_read,
        sweep,
    )

    _check_dates(args)
    spans = load_spans(args.spans) if args.spans else []
    tracks = [(Path(p), _read_track(Path(p))) for p in args.track or ()]
    speeds = default_speeds()
    if args.fast_kmh is not None:
        speeds["fast_kmh"] = args.fast_kmh

    c = _client(args)  # no cache: what is on the profile has to be what is there now
    library, assets, unplaced = _photo_library(args, unplaced=True)
    # All of it, whatever its date: a run from before `--since` may be the first half of one
    # that is on the list, and what lies between two runs may be years back.
    origins = sorted({"own-camera", *(args.origin or ())})  # the camera is always read
    _print_glasses(assets, origins, "--origin glasses")
    shots, _ = grade_by_origin(assets, spans, origins, since=dt.date.min, **speeds)
    mine = {a.uuid: a for a in assets if a.origin in origins}
    in_dates = lambda day: args.since <= day <= (args.until or day)  # noqa: E731
    other = sum(a.origin not in origins and in_dates(a.date) for a in assets)
    # They are of no place, and their days are not days with no photo.
    nowhere = [p.date for p in unplaced if p.origin in origins]

    catalogue = _catalogue(c)
    homes = list(args.home or ())
    for flag, ids in (("--focus", args.focus or ()), ("--home", [h.region for h in homes])):
        if unknown := sorted({r for r in ids if r not in catalogue}):
            raise WanderfillError(f"{flag}: region {', '.join(map(str, unknown))} is not in the "
                                  "list of regions; give the id as NomadMania has it")
    if not homes:
        _home_hint(c, catalogue)
    print("placing the photos on the map; the first run reads many map tiles, and later runs "
          "find them on the disk...", file=sys.stderr)
    show = _progress_printer()
    with _map_errors():
        tiles = _Tiles(TileReader())
        resolve = region_resolver(
            RegionResolver(catalogue, reader=tiles, zoom=ZOOM).from_tiles)
        obs = observe(shots, resolve, on_progress=lambda n, of: show("photos placed", n, of))
        # Near the camera, a glasses shot in another region is held against it by the map.
        obs = against_camera_in(obs, speeds["fast_kmh"])
        track = _track_rows(tracks, resolve)

    gaps = sorted({*SWEEP_GAPS, args.gap_days})
    when = {"since": args.since, "until": args.until, "track": track}
    flights = {"flight_days": not args.no_flight_days}
    how = {**flights, "unplaced": set(nowhere)}
    regions = regions_to_read(obs, gaps=gaps, **when, **how)
    print(f"reading the visits of {len(regions)} region(s)...", file=sys.stderr)
    snapshot = c.snapshot(regions)
    visits = visits_in(snapshot)
    runs = judge(find_runs(obs, gap_days=args.gap_days, track=track, **how), obs, visits,
                 assets=mine, home=homes, **when)
    chosen = ({"focus": sorted(set(args.focus))} if args.focus else {}) | (
        {"home": home_ranges(homes)} if homes else {})
    fast = speeds["fast_kmh"]
    trip_list = build_list(
        runs, boundaries(runs, gap_days=args.gap_days, obs=obs, fast_kmh=fast),
        account=snapshot["account"], created=_now(),
        names={r: _region_name(row, r) for r, row in catalogue.items()},
        visits=visits, trips=trips_listed(c, runs),
        params={"since": args.since, "until": args.until, "gap_days": args.gap_days,
                "speeds": speeds, "spans": bool(args.spans), **flights, **chosen,
                **({"origins": origins} if origins != ["own-camera"] else {})},
        sources=_trip_sources(args, library, mine.values(), tracks, spans),
        no_track=args.no_track,
        coverage={"tiles_read": len(tiles.asked - tiles.unread),
                  "tiles_unread": len(tiles.unread),
                  "unread_photos": sum(o.place.state == "unread" for o in obs)},
        left_out=left_out(obs, since=args.since, until=args.until, other_origin=other,
                          no_place=sum(map(in_dates, nowhere))),
        sweep=sweep(obs, visits, gaps=gaps, fast_kmh=fast, home=homes, **when, **how),
        assets=mine)
    paths = _write_pair(Path(args.out), "trips", trip_list, render_page(trip_list))
    _print_trips(trip_list)
    _print_paths(paths)
    print("\nNothing was sent. Answer it yourself: in a conversation, where `trips ask` prints "
          "the questions and `trips answer` keeps your replies, or on the page. Then")
    if str(paths[1]).isprintable():
        print(f"  wanderfill trips ask {shlex.quote(str(paths[1]))}")
        print(f"  wanderfill trips plan {shlex.quote(str(paths[1]))} trips-answers.json")
    else:
        print("run `trips plan` on the list and the answers. The command cannot be shown here, "
              "for the name of the list has characters in it that a terminal does not show.")
    return 3 if any(trip_list.not_read) else 0


def _print_home_and_focus(m) -> None:
    """What the owner's --home and --focus did, by region."""
    from ..plan.model import one_line
    from ..plan.trip_list import homes_of
    from ..plan.trips import HOME_PART, in_focus

    names = {r.region: one_line(r.name) for r in m.runs}
    name = lambda region: f"{region} ({names.get(region, 'no run on this list')})"  # noqa: E731
    for h in homes_of(m.params):
        n = sum(h.holds(r) for r in m.runs)
        print(f"  home {name(h.region)}, from {h.first or 'any day'} to {h.last or 'any day'}: "
              f"{_n(n, 'run')} folded")
    for r in (r for r in m.runs if HOME_PART in r.flags):
        print(f"  {name(r.region)}, {r.first} to {r.last}: partly inside a home range you gave, "
              "so it is asked about as any other")
    if focus := m.params.get("focus"):
        parts = in_focus(m.runs, m.boundaries, focus)
        shown = sum(map(len, parts))
        print(f"  focus on {', '.join(map(name, focus))}: {_n(len(parts), 'trip')} with "
              f"{_n(shown, 'run')} shown, {_n(len(m.runs) - shown, 'run')} not shown")


def _home_hint(c: NomadMania, catalogue: dict) -> None:
    """One line, where the profile names a home and the owner gave none. Nothing is folded."""
    try:
        said = c.home_regions()
    except (ApiError, KeyError, TypeError, ValueError):
        return
    if said:
        names = ", ".join(f"{r} ({_region_name(catalogue.get(r, {}), r)})" for r in said)
        print(f"your profile says home is {names}; pass --home ID[:FROM[:TO]] to fold it, with "
              "the dates it was home. Nothing was folded.")


def _catalogue(c: NomadMania) -> dict[int, dict]:
    try:
        catalogue = c.regions()
    except (AttributeError, KeyError, TypeError, ValueError) as exc:
        raise WanderfillError(f"the list of regions cannot be read: {exc!r}") from None
    if not catalogue:  # every photo would be in a region that is not in it
        raise WanderfillError("the list of regions came back empty")
    return catalogue


def _region_name(row: dict, region: int) -> str:
    return str(row.get("name") or row.get("region_name") or f"region {region}")


def _read_track(path: Path):
    """A track, with every place of every day, for one that is lost is a barrier that is lost.

    One that cannot be read is an error, and so is an empty one.
    """
    from ..sources.files import load_every

    name = _shown(path)
    try:
        track = load_every(path)
    except Exception as exc:  # whatever a parser makes of a file that is not its own
        raise WanderfillError(f"{name} cannot be read as a track: {_shown(exc)}") from None
    if not track.points:
        raise WanderfillError(f"{name} has no day and coordinate in it that can be read")
    for p in track.points:
        if not (-90 <= p.lat <= 90 and -180 <= p.lon <= 180):  # nor is NaN
            raise WanderfillError(f"{name}: the coordinate of {p.date} is not on this planet")
    return track


def _track_rows(tracks, resolve) -> list[tuple]:
    """The rows as :func:`~wanderfill.plan.trips.find_runs` takes them.

    Inside a region and beside it are both the region. A row that could not be placed in one
    is ``None``, which is no region and is not a silent day either.
    """
    places: dict[tuple[float, float], int | None] = {}
    for p in (p for _, track in tracks for p in track.points):
        if (p.lat, p.lon) not in places:
            r = resolve(p.lat, p.lon)
            places[p.lat, p.lon] = None if r.unread or r.stale else r.region
    return [(p.date, places[p.lat, p.lon]) for _, track in tracks for p in track.points]


def _trip_sources(args, library: Path, photos, tracks, spans) -> list[dict]:
    def source(kind: str, path: Path, firsts, lasts, sha256=None, skipped=0) -> dict:
        firsts, lasts = list(firsts), list(lasts)
        return {"kind": kind, "label": path.name or kind, "sha256": sha256,
                "first": min(firsts, default=None), "last": max(lasts, default=None),
                "count": len(firsts), "skipped": skipped}

    days = [a.date for a in photos]
    out = [source("photos", library, days, days)]
    for path, track in tracks:
        days = [p.date for p in track.points]
        out.append(source("track", path, days, days, _sha256(path), track.skipped))
    if args.spans:
        path = Path(args.spans)
        out.append(source("spans", path, [s.first for s in spans], [s.last for s in spans],
                          _sha256(path)))
    return out


def _sha256(path: Path) -> str:
    try:
        return hashlib.sha256(path.read_bytes()).hexdigest()
    except OSError as exc:
        raise WanderfillError(f"{_shown(path)} cannot be read: {exc.strerror or exc}") from None


def _print_trips(m) -> None:
    """Counts, and what was read. The runs and their regions are on the page."""
    from ..plan.model import one_line
    from ..plan.trips import kind_of

    p = m.params
    print(f"account {m.account}: days from {p['since']} to {p['until'] or 'the newest one'}, "
          f"over {p['speeds']['fast_kmh']:g} km/h is in the air")
    print("\nsources:")
    units = {"photos": ("Photos", "photos"), "track": ("track", "rows"),
             "spans": ("spans", "spans")}
    for s in m.sources:
        kind, unit = units[s["kind"]]
        span = f", {s['first']} to {s['last']}" if s["count"] else ""
        lost = f", {_n(s['skipped'], 'row')} could not be read" if s["skipped"] else ""
        print(f"  {kind} {one_line(s['label'])}: {s['count']} {unit}{span}{lost}")
    if m.no_track:
        print("  You said there is no day-by-day track for these dates.")
    print("\nleft out, of the photos of these dates:")
    for name, why in TRIP_LEFT_OUT.items():
        if name in m.left_out:
            print(f"  {m.left_out[name]:>7,}  {why}")

    if m.runs:
        print(f"\n{_n(len(m.runs), 'run')}, days of photos inside one region:")
        for status, what in (
            ("offered", "offered"), ("held", "held, which your own words can release"),
            ("fixed", "that nothing releases"), ("there", "on the profile already"),
            ("home", "at home, as you said: folded, and no answer is asked"),
        ):
            of = [r for r in m.runs if r.status == status]
            if status == "home" and "home" not in p:
                continue
            print(f"  {len(of):>5}  {what}")
            kinds = [kind for r in of
                     for kind in {kind_of(x) for x in r.reasons} - {"there", "home"}]
            for kind in sorted(set(kinds)):
                print(f"         {kinds.count(kind):>5} {kind}")
        _print_home_and_focus(m)
        if "glasses" in p.get("origins", ()):
            alone = sum(r.glasses == r.photos for r in m.runs)
            mixed = sum(0 < r.glasses < r.photos for r in m.runs)
            print(f"  {_n(alone, 'run')} resting on photos of your glasses alone, with the "
                  f"phone's position; {_n(mixed, 'run')} on your glasses and your camera")
        print(f"  {_n(sum(bool(r.flight) for r in m.runs), 'run')} with a flight day at an end"
              if p["flight_days"] else "  flight days are not used, as you said")
        if p["flight_days"]:
            print(f"  {_n(sum(bool(r.includable) for r in m.runs), 'run')} with a day beside a "
                  "jump, which is out unless you include it on the page")
    else:
        print("\nNothing is on this list: no photo of these dates is proof of a day in a region.")
    print("\nthe same photos at other gaps, in days:")
    print(f"  {'gap':>4}{'runs':>7}{'cuts to answer':>16}{'held':>7}")
    for r in m.sweep:
        print(f"  {r.gap_days:>4}{r.runs:>7}{r.suggested:>16}{r.held:>7}"
              + ("  (this list)" if r.gap_days == p["gap_days"] else ""))

    print(f"\ntrips on the profile that can be over these days: {len(m.trips)}")
    for t in m.trips:
        words = f": {one_line(t['description'])}" if t["description"] else ""
        print(one_line(f"  trip {t['id']}, {t['date_from'] or 'no date'} to "
                       f"{t['date_to'] or 'no date'}{words}"))
    cov = m.coverage
    print(f"\nmap tiles: {cov['tiles_read']:,} read, {cov['tiles_unread']:,} not read")
    if any(m.not_read):
        _, photos, rows = m.not_read
        print(f"This list is incomplete: {_n(photos, 'photo')} could not be put in a region, and "
              f"{_n(rows, 'row')} of a track could not be read and counts for nothing, so a day "
              "that would end a run can be missing. Run it again, or mend the file first.")


def cmd_trips_plan(args) -> int:
    """The plan of the trips that the answers make. Writes one file, or none."""
    from ..plan.trip_list import TripList, read_answers
    from ..plan.trip_plan import plan_trips

    path = _new_plan_path(args, "plan-trips.json")
    m = TripList.load(args.list)
    answers, sha256 = read_answers(args.answers, m)
    got = plan_trips(m, answers, _client(args), answers_sha256=sha256, max_rows=args.max_rows)
    _print_not_made(m, got.not_made)
    if any(m.not_read):
        tiles, photos, skipped = m.not_read
        print(f"The list was incomplete: {_n(tiles, 'map tile')}, the place of "
              f"{_n(photos, 'photo')} and {_n(skipped, 'row')} of a track could not be read when "
              "it was made.")
    if not got.plan.ops:
        print("No trip comes of these answers. No plan was written.")
        return 0
    rows = [r for op in got.plan.ops for r in op.regions]
    _write_plan(path, got.plan, f"{_n(len(got.plan.ops), 'trip')}, {_n(len(rows), 'region visit')}")
    print(f"{_n(len(got.marks), 'region')} will be marked that are not marked now.")
    if stored := len(rows) - len(got.marks):
        low = sum(r["quality"] < MARKS_REGION_FROM for r in rows)
        print(f"{_n(stored, 'visit')} will be stored and mark nothing: {low} at quality 1, "
              f"{stored - low} in a region that is marked already.")
    print("one kind, trips; read it with `show -v`, then `check`")
    return 0


def cmd_trips_ask(args) -> int:
    """What still takes an answer, for a conversation. Reads two files, writes nothing."""
    from ..plan.trip_ask import questions
    from ..plan.trip_list import TripList, read_answers

    m = TripList.load(args.list)
    answers = read_answers(args.answers, m)[0] if args.answers else None
    q = questions(m, answers)
    if args.json:
        print(json.dumps(q, ensure_ascii=False, indent=1))
    else:
        _print_questions(m, q)
    return 3 if not q["complete"] else 0


def _print_questions(m, q) -> None:
    from ..plan.model import one_line

    done = q["done"]["runs"] + q["done"]["cuts"]
    runs = sum(len(t["runs"]) for t in q["groups"])
    cuts = sum(len(t["cuts"]) for t in q["groups"])
    print(f"list {m.sha256[:12]}, account {m.account}: {_n(runs, 'stay')} and "
          f"{_n(cuts, 'cut')} to answer, in {_n(len(q['groups']), 'group')}"
          + (f"; {done} answered already" if done else ""))
    if any(m.not_read):
        print("This list is incomplete: something could not be read when it was made. Run "
              "`trips review` again before asking.")
    words = ", ".join(f"{k} {v}" for k, v in q["quality"].items())
    print(f"A stay takes one of: {words}; no (it was not a visit); ? (not sure). Below "
          f"{q['marks_from']} the visit is stored and the region is not marked. Blank is no "
          "answer, and holds its whole trip. Between two stays blank is the same trip. A stay "
          "that may not be over (open) starts a group of its own: the owner's words that it "
          "is over join it to the group before.")
    for t in q["groups"]:
        print(f"\ngroup {t['first']} to {t['last']}")
        for r in t["runs"]:
            print(one_line(f"  [{r['id']}] {r['name']} ({r['region']}), {r['first']} to "
                           f"{r['last']}: {r['status']}"))
            silent = f", none on {', '.join(r['silent'])}" if r["silent"] else ""
            print(f"      photos on {_n(r['days'], 'day')}{silent}; {_n(r['photos'], 'photo')}, "
                  f"{r['first_photo']} to {r['last_photo']}; evidence {r['evidence']}")
            if r["glasses_words"]:
                print(f"      {r['glasses_words']}")
            for line in (*r["flags"], *r["reasons"]):
                print(one_line(f"      {line}"))
            if r["flight_days"]:
                print(f"      flight day, in unless left out: {', '.join(r['flight_days'])}")
            if r["includable_days"]:
                print(f"      day beside a jump, out unless included: "
                      f"{', '.join(r['includable_days'])}")
            for v in r["visits"]:
                print(f"      on the profile: visit {v['id']}, {v['date_from'] or 'no date'} to "
                      f"{v['date_to'] or 'no date'}, quality {v['quality']}")
            if r["answer"]:
                so_far = json.dumps(r["answer"], ensure_ascii=False)
                print(one_line(f"      answered so far: {so_far}; still missing: "
                               f"{', '.join(r['missing'])}"))
            takes = ", ".join(r["takes"])
            need = (" A quality needs the owner's own words." if r["needs_words"] else
                    " A quality needs the owner's own words, except 1."
                    if r["one_needs_no_words"] else "")
            print(f"      takes: {takes}.{need}")
        plain = [c for c in t["cuts"] if not c["suggestions"] and not c["between_groups"]]
        if plain:
            print(f"  {_n(len(plain), 'other place')} between two stays of this group, where "
                  "nothing suggests a new trip: blank is the same trip; ids in --json")
        for c in t["cuts"]:
            if c in plain:
                continue
            why = f" ({', '.join(c['suggestions'])})" if c["suggestions"] else ""
            note = (": blank is a new trip while the stay after it has no words, and the same "
                    "trip once it has them" if c["between_groups"] else "")
            print(f"  between [{c['before']}] and [{c['after']}]: cut or same{why}{note}")
        for a in t["also"]:
            print(one_line(f"  also in it, no answer: [{a['id']}] {a['name']}, {a['status']}"))


def cmd_trips_answer(args) -> int:
    """Write the owner's answers from a conversation into the answers file."""
    from ..plan.trip_ask import days_of, pairs, record
    from ..plan.trip_list import TripList

    m = TripList.load(args.list)
    runs: dict[str, dict] = {key: {"a": a} for key, a in pairs(args.run, "ANSWER").items()}
    for key, words in pairs(args.words, "TEXT").items():
        runs.setdefault(key, {})["words"] = words
    for field, specs in (("out", args.out), ("in", args.include)):
        for key, given in days_of(specs).items():
            runs.setdefault(key, {})[field] = given
    cuts = pairs(args.cut, "cut or ID=same")
    got = record(args.answers, m, args.said, runs, cuts, replace=args.replace)
    print(f"{args.answers}: {_n(len(got['runs']), 'stay')} and "
          f"{_n(len(got['cuts']), 'cut')} answered; nothing was sent")
    print(f"then: wanderfill trips plan {shlex.quote(str(args.list))} "
          f"{shlex.quote(str(args.answers))}")
    return 0


def _n(n: int, one: str) -> str:
    return f"{n} {one}" + ("" if n == 1 else "s")


def _print_not_made(m, not_made) -> None:
    from ..plan.model import one_line

    titles = {r.id: one_line(f"{r.name} ({r.region}), {r.first} to {r.last}") for r in m.runs}

    def named(reason: str) -> str:
        return one_line(RUN_ID.sub(lambda id: titles.get(id[0], id[0]), reason))

    if not_made:
        print("held, and in no trip of this plan:")
    for n in not_made:
        print("  " + "; ".join(titles[id] for id in n.runs))
        for reason in n.reasons:
            print(f"      {named(reason)}")


def cmd_state(args) -> int:
    """Read-only view of the hand-ticked lists, which nothing derives for you.

    These exist because two of them were found sitting at or near zero on a
    profile with 391 regions: nothing fills KYE or a series in from your visits,
    so an unread list looks identical to a list you have nothing for.
    """
    c = _client(args)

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
    c = _client(args, cached=True)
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


def _print_apply_report(report) -> None:
    from ..plan.apply import CLOSE_BY_HAND
    from ..plan.model import one_line

    print(
        f"\nattempted {report.attempted}, succeeded {report.succeeded}, "
        f"failed {report.failed}, skipped {report.skipped}"
    )
    for label in report.already:
        print(f"  already ticked, not sent: {one_line(label)}")
    for e in report.errors:
        print(f"  error: {one_line(e)}")
    # Read back from the server, not from the responses. Printed, because a
    # verify file nobody opens is the habit that lapses.
    seen = report.verified
    for m in seen.get("mismatches", []):
        print(f"  MISMATCH: {m}")
    for n in seen.get("not_counted", []):
        print(f"  not counted: region {n['region']} — {n['why']} (quality {n['quality']})")
    for u in seen.get("unproven", []):
        print(f"  UNPROVEN: {u}")
    for t in seen.get("phantom_trips", []):
        print(f"  the visit in region {t['region']} is in trip {t['trip_id']}, "
              "as the server makes one for every visit added")
    if lost := seen.get("uncertain"):
        print(f"  UNCERTAIN: {lost['kind']} {lost['label']!r} (key {lost['key']}): its entry in "
              f"{lost['journal']} stays open. Read now:")
        if lost["answer"] is not None:
            print(f"    the server answered {lost['answer']}")
        for line in lost["now"]:
            print(f"    {line}")
        print(f"    {CLOSE_BY_HAND}")


def cmd_apply(args) -> int:
    """Run a plan and print what the server shows afterwards.

    Exits 1 if a run that finished has a mismatch, an unproven line or a verify
    file that could not be written; a transit that does not mark its region, and
    the trip the server makes around every new visit, are expected and are not
    among those. A plan that is not valid, or a file that is not a plan, is 1 too.
    A failed op is raised again after the report of what landed is printed, and
    :func:`main` returns 2 for it, or 130 for Ctrl-C.
    """
    from ..plan.apply import apply_plan, tick_name, tick_of
    from ..plan.model import Plan, one_line, validate

    plan = Plan.load(args.plan)
    ops = plan.to_apply()
    print(f"plan {args.plan}: {len(ops)} op(s) in the apply bucket")
    if problems := validate(plan):
        print(f"\nThis plan is not valid; nothing was sent ({len(problems)} problem(s)):")
        for p in problems:
            print(f"  ✗ {p}")
        return 1
    c = _client(args)
    if not args.confirm:
        print(
            "\nDry run. Nothing was sent.\n"
            "Re-run with --confirm to execute. Ops left in the 'review' bucket are\n"
            "never executed — edit the plan file to promote them."
        )
        return 0

    def said(op):
        which = f"{tick_name(op)}: " if tick_of(op) else ""
        return f"{op.kind:13} {which}{one_line(op.label)[:56]}"

    def progress(i, total, op, ok):
        mark = "ok " if ok else "ERR"
        print(f"  [{i:4}/{total}] {mark} {said(op)}")

    def skipped(i, total, op):
        print(f"  [{i:4}/{total}] skip {said(op)} (ticked already, not sent)")

    try:
        report = apply_plan(
            c, plan,
            workdir=Path(args.workdir),
            confirm=True,
            max_writes=args.max_writes,
            on_progress=progress,
            also=(DEFAULT_WORKDIR,),
            on_read_back=lambda line: print(f"\n{line}", flush=True),
            on_skip=skipped,
        )
    except (Exception, KeyboardInterrupt) as exc:
        if hasattr(exc, "report"):  # the run had started; a refusal has none
            # A closed or odd stdout, or another Ctrl-C, must not replace the error
            # that ended the run.
            with contextlib.suppress(OSError, ValueError, KeyboardInterrupt):
                _print_apply_report(exc.report)
        raise
    _print_apply_report(report)
    if not report.errors and (hint := _series_hint(ops)):
        print(hint)
    seen = report.verified
    return 1 if report.errors or seen.get("mismatches") or seen.get("unproven") else 0


VISIT_KINDS = ("add_visit", "update_visit", "create_trip")


def _series_hint(ops) -> str | None:
    """The command that asks about the series near the days these visits cover.

    A visit ticks nothing in a series, and the owner asked (2026-12-06) to be
    reminded of them whenever regions go on, so that none is forgotten. Only a
    hint: it reads nothing and suggests no item. Full dates only; a year-only or
    undated visit has no days to look at.
    """
    days = []
    for op in ops:
        if op.kind not in VISIT_KINDS:
            continue
        for d in (op.date_from, op.date_to):
            if isinstance(d, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", d):
                days.append(d)
    if not days:
        return None
    return (
        "\nseries near these days are not ticked by a visit; to be asked about them:\n"
        f"  wanderfill series review --since {min(days)} --until {max(days)}"
    )


def _visit_snapshot(v) -> dict:
    """Everything needed to put a visit back, as JSON. Trip membership cannot be
    restored by ``add_visit`` — it is recorded so the loss is at least visible."""
    return {
        "id": v.id, "region": v.region, "quality": v.quality,
        "date_from": _iso(v.date_from), "date_to": _iso(v.date_to), "trip_id": v.trip_id,
    }


def _fmt_visit(v) -> str:
    return (
        f"visit {v.id} quality {v.quality} ({QUALITY.get(v.quality, '?')}) "
        f"{_iso(v.date_from) or 'undated'} → {_iso(v.date_to) or 'undated'}"
        + (f", owned by trip {v.trip_id}" if v.trip_id else ", standalone")
    )


def _undo(
    args, *, kind: str, key: str, label: str, preview: list[str], snapshot: object, run,
    on_open=None, on_close=None,
) -> int:
    """The shared shape of every ``wanderfill delete`` kind, and of ``sync-header``.

    Print what is about to be removed; stop unless ``--confirm``, with 2 and what
    blocks it if the account's journals would refuse a ``--confirm`` as they are
    now (read without the lock, nothing created, and read again under it); write an
    ``open`` journal entry *before* the request, carrying the full ``snapshot``
    of what is about to go so it can be put back; run the one client call,
    which does its own read-back; close the entry.

    What closes the entry is what closes an apply's: an outcome that proves
    nothing changed (``_proves_nothing_changed``) — the client refused before
    sending, or the server refused the write itself, with an ``ERROR`` body, a
    401/403 or another 4xx. Everything else — a lost answer, a read-back that
    disagrees or died (:class:`VerificationFailed`, whatever it died of), a bug —
    leaves the entry open and says how to close it, and **any** open entry in the
    account's journals, an apply's included, blocks every further write until the
    owner has read the server and closed it by hand. That includes an open entry
    for a different id: a region cannot be cleared while one of its visits is in
    an unknown state. The account's lock is held from that check to the last line,
    in ``--workdir`` and the default directory; a third one is not seen.

    ``on_open`` is given the error that left an entry open and the journal's path,
    and returns lines to print below it: what is known about the state it left.
    ``on_close`` is given the path and returns lines for an entry that closed, refused
    or done.
    """
    from types import SimpleNamespace

    from ..plan.apply import (
        CLOSE_BY_HAND,
        Journal,
        _proves_nothing_changed,
        account_lock,
        describe_open,
        make_workdir,
        open_entries,
    )

    for line in preview:
        print(line)
    c = args._client
    workdir = Path(args.workdir)
    dirs = (workdir, DEFAULT_WORKDIR)
    if not args.confirm:
        try:
            blocks = describe_open(open_entries(dirs, c.account_id()))
            blocks += [CLOSE_BY_HAND] if blocks else []
        except (DriftError, JournalCorrupt) as exc:
            blocks = [str(exc)]
        if blocks:
            print("\nDry run. Nothing was sent, and --confirm would be refused:")
            for line in blocks:
                print(line)
            return 2
        print("\nDry run. Nothing was sent. Re-run with --confirm to do it.")
        return 0

    if not (args.reason or "").strip():
        print("--confirm needs --reason 'why this is wrong' — it goes into the journal")
        return 2

    make_workdir(workdir)
    account = c.account_id()
    journal = Journal(workdir / f"deletes-{account}.ndjson")
    op = SimpleNamespace(key=key, kind=kind, label=f"{label} — reason: {args.reason.strip()}")
    with account_lock(dirs, account):
        if stuck := open_entries(dirs, account):
            for line in describe_open(stuck):
                print(line)
            print(CLOSE_BY_HAND)
            return 2
        try:
            journal.opening(op, snapshot=snapshot)
            try:
                removed = run()
            except Exception as exc:
                if not _proves_nothing_changed(exc):
                    raise
                journal.note(op, None, error=str(exc))
                print(f"refused, nothing changed: {exc}")
                for line in on_close(journal.path) if on_close else ():
                    print(line)
                return 1
            journal.note(op, removed)
        except (Exception, KeyboardInterrupt) as exc:
            if not _settled(journal, key):
                print(f"journal entry left OPEN: {key} in {journal.path}\n{CLOSE_BY_HAND}")
                for line in on_open(exc, journal.path) if on_open else ():
                    print(line)
            if not isinstance(exc, WanderfillError):
                raise
            print(f"error: {exc}")
            return 1
        print(f"done; server confirms. journal: {journal.path}")
        for line in on_close(journal.path) if on_close else ():
            print(line)
        return 0


def _settled(journal, key: str) -> bool:
    """Whether ``key`` is known not to be open; a journal that cannot be read does not say."""
    try:
        return key not in journal.unresolved()
    except WanderfillError:
        return False


def cmd_delete(args) -> int:
    """Undo one thing the user has named by id. Dry run unless ``--confirm``.

    Writes, per kind, exactly one request:
      visit   quickEnter/delete-visit {id}        one visit record
      trip    trips/delete-trip {trip_id}         the trip AND every visit it owns
      region  quickEnter/set-not-visited {region} every visit on the region
      dare    quickEnter/updateMQP {region, visits: 0}
      kye     kye/set-kye {qid, visited: 0}
    Why it is safe: each client method reads the thing first and refuses if it
    is not there, reads it back afterwards and raises if it still is; region and
    trip deletions are bound to the previewed set of visits/regions and refuse
    if it changed; trip-owned visits need ``--allow-trip-owned``; the full
    record is journalled before the request goes out; any unfinished entry in
    the account's journals blocks all further writes; no other run may be writing
    to the account; and there is no way to pass more than one id.
    What it costs: whatever is listed in the preview leaves the profile. Region
    and country counts follow at once; YES and the country row lag by up to an
    hour. The preview prints enough to put each thing back by hand.
    """
    c = _client(args)
    args._client = c
    kind, ident = args.kind, args.id

    if kind == "visit":
        if args.region is None:
            print("delete visit needs --region REGION_ID (the region the visit is on)")
            return 2
        visits = c.visits_for_region(args.region)
        target = next((v for v in visits if v.id == ident), None)
        if target is None:
            ids = ", ".join(str(v.id) for v in visits) or "none"
            print(f"visit {ident} is not on region {args.region} (visits there: {ids})")
            return 2
        others = len(visits) - 1
        print(f"region {args.region}: {_fmt_visit(target)}")
        if target.trip_id is not None and not args.allow_trip_owned:
            print(f"it belongs to trip {target.trip_id} and would leave that trip too; "
                  "pass --allow-trip-owned if that is what you mean")
            return 2

        def run_visit():
            gone = c.delete_visit(ident, args.region, allow_trip_owned=args.allow_trip_owned)
            return _visit_snapshot(gone)

        return _undo(
            args, kind="delete_visit", key=f"delete_visit:{args.region}:{ident}",
            label=f"region {args.region} {_fmt_visit(target)}",
            preview=[
                (f"the region keeps {others} other visit(s)" if others
                 else "this is the region's ONLY visit: the region leaves the profile"),
            ],
            snapshot=_visit_snapshot(target),
            run=run_visit,
        )

    if kind == "region":
        visits = c.visits_for_region(ident)
        if not visits:
            print(f"region {ident} has no visits — nothing to clear")
            return 2
        print(f"region {ident} has {len(visits)} visit(s); ALL of them go:")
        for v in visits:
            print(f"  {_fmt_visit(v)}")
        owned = [v for v in visits if v.trip_id is not None]
        if owned and not args.allow_trip_owned:
            print(f"{len(owned)} of them belong to trips and would leave those trips too; "
                  "pass --allow-trip-owned if that is what you mean")
            return 2
        if not args.all_visits:
            print("this kind removes every visit on the region. If one visit is the problem, "
                  "use `delete visit <id> --region` instead; otherwise pass --all-visits")
            return 2

        def run_region():
            gone = c.clear_region(
                ident, allow_trip_owned=args.allow_trip_owned, expect_ids=[v.id for v in visits]
            )
            return [_visit_snapshot(v) for v in gone]

        return _undo(
            args, kind="clear_region", key=f"clear_region:{ident}",
            label=f"region {ident}: {len(visits)} visit(s)",
            preview=["the region leaves the profile"],
            snapshot=[_visit_snapshot(v) for v in visits],
            run=run_region,
        )

    if kind == "trip":
        try:
            trip = c.trip(ident).get("trip", {})
        except ApiError as exc:
            print(f"trip {ident}: {exc.description} — not on this account, or already gone")
            return 2
        regions = trip.get("regions", [])
        region_ids = [r.get("region", r.get("id")) for r in regions]

        def run_trip():
            return c.delete_trip(ident, expect_regions=region_ids)

        return _undo(
            args, kind="delete_trip", key=f"delete_trip:{ident}",
            label=f"trip {ident} {trip.get('date_from')}..{trip.get('date_to')} "
                  f"{len(regions)} region(s)",
            preview=[
                f"trip {ident}: {trip.get('date_from')} → {trip.get('date_to')} "
                f"'{trip.get('description', '')}'",
                f"it owns {len(regions)} visit(s), and they are deleted WITH the trip "
                "(add_visit can re-create them standalone, not inside this trip):",
            ] + [
                f"  region {r.get('region', r.get('id'))} {r.get('region_name', '')[:50]} "
                f"q{r.get('quality')} {r.get('date_from')} → {r.get('date_to')}"
                for r in regions
            ],
            snapshot=trip,
            run=run_trip,
        )

    if kind == "dare":
        def run_dare():
            c.unmark_dare(ident)
            return {"unmarked_dare": ident}

        if ident not in c.visited_dare_ids():
            print(f"DARE area {ident} is not marked — nothing to un-mark")
            return 2
        return _undo(
            args, kind="unmark_dare", key=f"unmark_dare:{ident}", label=f"DARE {ident}",
            preview=[f"DARE area {ident} is marked; un-marking it (updateMQP visits=0)"],
            snapshot={"dare": ident, "was_marked": True},
            run=run_dare,
        )

    if kind == "kye":
        def run_kye():
            c.unmark_kye(ident)
            return {"unticked_kye": ident}

        k = c.kye()
        ticked = {int(q) for q in k.get("visited", [])}
        if ident not in ticked:
            print(f"KYE quadrant {ident} is not ticked — nothing to un-tick")
            return 2
        return _undo(
            args, kind="unmark_kye", key=f"unmark_kye:{ident}", label=f"KYE {ident}",
            preview=[
                f"KYE quadrant {ident} is ticked ({len(ticked)} of {k.get('max', '?')} ticked); "
                "un-ticking it (set-kye visited=0)",
                "note: KYE has been seen to gain quadrants on its own; re-read the count later",
            ],
            snapshot={"kye": ident, "was_ticked": True, "ticked_count_before": len(ticked)},
            run=run_kye,
        )

    print(f"unknown kind {kind!r}")
    return 2


def cmd_sync_header(args) -> int:
    """Widen one trip's dates to span its regions. Dry run unless ``--confirm``.

    Writes exactly one request, ``trips/update-trip``, for the one trip id given.
    **The server deletes the trip and its visits and creates new ones**: the same
    dates, qualities and description under new ids. It is the named exception to
    AGENTS.md rule 2, approved by the owner on 2026-11-24.
    Why it is safe: the preview and the write are one piece of client code, so
    every refusal that reads can find (nothing to widen, a header that would be
    shortened, a year-only region, a row and visit that disagree, not exactly one
    visit per region) comes here and not after a ``--confirm``; the write is bound
    to the previewed header, description, rows and visits, and refuses if any of
    them changed; the trip as read and every visit in its regions are journalled
    before the request; the new trip and its visits are read back and compared;
    and it goes through ``_undo``, so an open entry or another run stops it, and an
    outcome that is not proved stays open and is never sent again.
    How the dates are derived: the earliest and the latest date of its own regions.
    What it costs: every id listed in the preview is dead afterwards, and so is any
    saved plan that names one.
    """
    c = _client(args)
    args._client = c
    ident = args.trip_id
    try:
        shown = c.preview_trip_header(ident)
    except ApiError as exc:
        print(f"trip {ident}: refused, nothing was sent: {exc}")
        return 2
    names = {int(r["id"]): str(r.get("region_name") or "")[:50] for r in shown.trip["regions"]}
    key = f"sync_trip_header:{ident}"
    began: list[bool] = []
    result: dict = {}

    def run_sync():
        began.append(True)
        out = c.sync_trip_header(ident, expect_rows=shown.expect_rows)
        result.update(
            old_trip_id=ident, trip_id=out["trip_id"],
            visits=[{"region": rid, "old": out["old_visits"][rid], "new": new}
                    for rid, new in out["visits"].items()],
            was=out["was"], now=out["now"], response=out["response"],
        )
        return result

    def saved_copy(journal) -> str:
        return ("The saved copy of the trip and of every visit in its regions is the 'snapshot' of "
                f"the last open line of {key} in {journal}.")

    def what_changed() -> list[str]:
        def ids(name: str, old: int, new: int) -> str:
            return f"{name} {old} → {new}" if old != new else f"{name} {old} kept its id"

        pairs = [(ident, result["trip_id"]), *((v["old"], v["new"]) for v in result["visits"])]
        return [
            f"{ids('trip', *pairs[0])}; it reads {'..'.join(result['now'])}, was "
            f"{'..'.join(result['was'])}",
            *(f"  region {v['region']}: {ids('visit', v['old'], v['new'])}"
              for v in result["visits"]),
            "Record the new ids: whatever names the old ones is stale."
            if any(old != new for old, new in pairs) else "No id changed.",
        ]

    def at_the_end(journal) -> list[str]:
        return [*(what_changed() if result else ()), saved_copy(journal)]

    def what_is_known(exc, journal) -> list[str]:
        """Said under an entry left open, and nothing here that reads have not shown."""
        if not began or getattr(exc, "nothing_sent", False):
            return [f"Nothing was sent: trip {ident} was not saved by this run. To close the "
                    'entry, the owner appends a "done" line with "error" set.',
                    saved_copy(journal)]
        if result:
            lines = ["The save was read back and proved, only its journal line is missing:",
                     *what_changed()]
        elif hasattr(exc, "known"):
            lines = ["What the server showed afterwards:", *(f"  {x}" for x in exc.known),
                     "  new trips that could be its replacement: "
                     f"{exc.replacement_candidates or 'none found'}"]
        else:
            lines = [f"Whether trip {ident} was replaced is not known; it was not read back."]
        if not result:
            years = "-".join(sorted({d[:4] for d in shown.now}))
            lines.append(
                f"To look: the trips of {years} on the site, for one of "
                f"{shown.now[0]}..{shown.now[1]}; and `wanderfill export --full`, which has the "
                f"trip_id of every visit, for the visits of region(s) "
                f"{', '.join(map(str, shown.owned))}.")
        return [*lines, saved_copy(journal), "This tool sends nothing again and repairs nothing."]

    return _undo(
        args, kind="sync_trip_header", key=key,
        label=f"asked to widen trip {ident}, {shown.was[0]}..{shown.was[1]}, to "
              f"{shown.now[0]}..{shown.now[1]}, {len(shown.owned)} region(s)",
        preview=[
            f"trip {ident} '{shown.description}'",
            f"  its dates now:   {shown.was[0]} → {shown.was[1]}",
            f"  its dates after: {shown.now[0]} → {shown.now[1]}",
        ] + [
            f"  region {rid} {names[rid]}: visit {vid} quality {q} ({QUALITY.get(q, '?')}) "
            f"{a} → {b}" + (", hidden" if hidden else "")
            for rid, q, hidden, a, b, vid in shown.expect_rows[1:]
        ] + [
            f"The server does this by replacing the trip: it deletes trip {ident} and the "
            f"{len(shown.owned)} visit(s) above and creates new ones, with the same dates and "
            "qualities.",
            "EVERY trip and visit id listed here will change, and any saved plan naming one of "
            "them must be rebuilt.",
        ],
        snapshot={"trip": shown.trip,
                  "visits": [_visit_snapshot(v) for there in shown.visits.values() for v in there]},
        run=run_sync,
        on_open=what_is_known,
        on_close=at_the_end,
    )


# ------------------------------------------------------------------ parser


def _net_flags(parser) -> None:
    """``--refresh`` and ``--verbose`` for the commands that may read from the cache."""
    parser.add_argument("--refresh", action="store_true",
                        help="ignore the local cache and re-read everything from the server "
                             "(do this before copying into a form). Coordinates already "
                             "placed in a region keep it; delete the --cache file to re-ask")
    parser.add_argument("-v", "--verbose", dest="verbose_net", action="store_true",
                        help="print every request with its size and time")


def _day_arg(text: str) -> dt.date:
    """One spelling of a day: Python's own parser reads more than one."""
    with contextlib.suppress(ValueError):
        if (day := dt.date.fromisoformat(text)).isoformat() == text:
            return day
    raise argparse.ArgumentTypeError(f"{text!r} is not YYYY-MM-DD")


def _km_arg(text: str) -> float:
    with contextlib.suppress(ValueError):
        if 0 < (km := float(text)) <= MAX_RADIUS_KM:  # nor is NaN
            return km
    raise argparse.ArgumentTypeError(
        f"{text!r} is not a distance over 0 and up to {MAX_RADIUS_KM:g} km")


def _ids_arg(text: str) -> list[int]:
    """Region ids, one or more, with commas between."""
    out = []
    for part in text.split(","):
        part = part.strip()
        if not (part.lstrip("-").isascii() and part.lstrip("-").isdigit() and len(part) <= 9):
            raise argparse.ArgumentTypeError(f"{part!r} is not a region id")
        out.append(int(part))
    return out


def _homes_arg(text: str) -> list:
    """``ID[:FROM[:TO]]``, one or more, with commas between. FROM and TO are inclusive."""
    from ..plan.trips import Home

    out = []
    for part in text.split(","):
        bits = part.strip().split(":")
        if len(bits) > 3:
            raise argparse.ArgumentTypeError(f"{part!r} is not ID[:FROM[:TO]]")
        (region,) = _ids_arg(bits[0])
        first, last = (_day_arg(b) if b else None for b in [*bits[1:], "", ""][:2])
        if first and last and first > last:
            raise argparse.ArgumentTypeError(f"{part!r}: {first} is after {last}")
        out.append(Home(region, first, last))
    return out


def _gap_arg(text: str) -> int:
    if text.isascii() and text.isdigit() and len(text) <= 4 and (n := int(text)) >= 1:
        return n
    raise argparse.ArgumentTypeError(f"{text!r} is not a whole number of 1 or more")


def _kmh_arg(text: str) -> float:
    """A speed up to the one that no aircraft makes: beyond it nothing would be fast."""
    from ..plan.review import default_speeds

    top = default_speeds()["impossible_kmh"]
    with contextlib.suppress(ValueError):
        if 0 < (kmh := float(text)) <= top:  # nor is NaN
            return kmh
    raise argparse.ArgumentTypeError(f"{text!r} is not a speed over 0 and up to {top:g} km/h")


def _trips_parser(sub) -> None:
    tr = sub.add_parser(
        "trips",
        help="stays your photos show, to answer in a conversation or on a page, and a plan of "
             "trips from your answers",
        description="Reads the profile and your photos, writes local files, and sends nothing.",
    )
    tsub = tr.add_subparsers(dest="trips_command", required=True)
    r = tsub.add_parser(
        "review", help="write the page to answer: days of photos inside one region",
        description=(
            "Writes one page and the list behind it. You answer the page in a browser; it loads "
            "and sends nothing. Your own camera only, and your glasses with --origin glasses. "
            "The whole library is read and placed on "
            "the map, so the first run reads many map tiles. Exits 3, with both files written, "
            "if something could not be read and the list is not complete."
        ),
    )
    r.add_argument("--since", required=True, type=_day_arg, metavar="DATE",
                   help="YYYY-MM-DD, the first day, by the photo's own clock. A stay that began "
                        "before it is held")
    r.add_argument("--until", type=_day_arg, metavar="DATE",
                   help="YYYY-MM-DD, the last day. A stay that ended after it is held")
    r.add_argument("--gap-days", type=_gap_arg, default=2, metavar="N",
                   help="with 1, every day with no photo ends a stay; with 2, one such day does "
                        "not; with N, up to N-1 in a row do not (default: 2)")
    r.add_argument("--fast-kmh", type=_kmh_arg, metavar="N",
                   help="over this a photo is in the air (default: 150)")
    r.add_argument("--no-flight-days", action="store_true",
                   help="a stay ends on its last day with a photo on the ground; without this, "
                        "one day beside it with photos at the airport, at speed, is in it, and "
                        "you can leave it out on the page; and one with only photos beside an "
                        "impossible jump is out, and you can include it")
    r.add_argument("--spans", metavar="FILE",
                   help="JSON list of your own: dates and boxes whose photos prove nothing "
                        "(use none) or only an airport (use airports)")
    r.add_argument("--focus", type=_ids_arg, action="extend", metavar="ID[,ID...]",
                   help="region ids you name: the page shows only the trips with a stay in one "
                        "of them, whole, with their other stays. What is not shown holds none "
                        "of them")
    r.add_argument("--home", type=_homes_arg, action="extend", metavar="ID[:FROM[:TO]]",
                   help="a region that was your home, from FROM to TO (YYYY-MM-DD, inclusive; "
                        "either may be left out), and may be given again. A stay with all its "
                        "days on the ground in it takes no answer, and ends a trip and starts "
                        "the next; a flight day beside it does not count. Only "
                        "you say this: it is never read from your profile")
    t = r.add_mutually_exclusive_group(required=True)
    t.add_argument("--track", action="extend", nargs="+", metavar="FILE",
                   help="a day-by-day track (.csv, .gpx, .json, .geojson), and may be given "
                        "again. It proves nothing, and shows where you were on a day with no "
                        "photo")
    t.add_argument("--no-track", action="store_true",
                   help="say that there is no track that covers these dates")
    r.add_argument("--origin", action="append", choices=sorted(CAMERAS),
                   help="glasses: count Meta glasses too (photos and videos the Meta AI app "
                        "imported, with the phone's fix), each held against your camera. "
                        "Your own camera is always read")
    r.add_argument("--library", metavar="PATH",
                   help="path to a .photoslibrary (default: the standard one)")
    r.add_argument("--no-capture-source", action="store_true",
                   help="a photo with no app recorded is not your camera's even where the "
                        "library says a camera of this iCloud account took it: for an account "
                        "that somebody else's phone or iPad was signed in to")
    r.add_argument("--out", default="review/trips", metavar="DIR",
                   help="directory for the two files. They hold where you were and when")
    r.set_defaults(func=cmd_trips_review)

    pl = tsub.add_parser(
        "plan", help="make the plan of the trips that your answers make",
        description=(
            "Only stays you gave a quality are in it, each with its own days, and only whole "
            "trips. The profile is read again: if it is not what the list shows, no plan is "
            "made. The plan is read, checked and applied like any other."
        ),
    )
    pl.add_argument("list", metavar="LIST", help="the .json that `review` wrote")
    pl.add_argument("answers", metavar="ANSWERS",
                    help="the answers file: the one the page saved, or `trips answer` wrote")
    pl.add_argument("--plan", metavar="FILE",
                    help="where to write it (default: plan-trips.json); an existing file is "
                         "never replaced")
    pl.add_argument("--max-rows", type=_gap_arg, default=50, metavar="N",
                    help="refuse more region visits than this (default: 50)")
    pl.set_defaults(func=cmd_trips_plan)

    ak = tsub.add_parser(
        "ask", help="print what still takes an answer, to ask in a conversation",
        description=(
            "The page as text: the stays that take an answer, by the trip they would be in, "
            "with what the page shows of each, and the cuts between them. Nothing is suggested "
            "and nothing is written."
        ),
    )
    ak.add_argument("list", metavar="LIST", help="the .json that `review` wrote")
    ak.add_argument("--answers", metavar="FILE",
                    help="an answers file: what it answers is left out, and counted")
    ak.add_argument("--json", action="store_true", help="the same, as JSON")
    ak.set_defaults(func=cmd_trips_ask)

    an = tsub.add_parser(
        "answer", help="write answers the owner gave in a conversation into the answers file",
        description=(
            "Records the owner's own answers, with their reply word for word beside them, in "
            "the file that `trips plan` reads. It answers nothing itself: every answer and "
            "every word is the owner's. The file is checked as `trips plan` checks it before "
            "it is written."
        ),
    )
    an.add_argument("list", metavar="LIST", help="the .json that `review` wrote")
    an.add_argument("answers", metavar="ANSWERS", help="the answers file; made if not there")
    an.add_argument("--said", required=True, metavar="TEXT",
                    help="the owner's reply, exactly as they wrote it")
    an.add_argument("--run", action="append", default=[], metavar="ID=ANSWER",
                    help="a stay and its answer: a quality 1 to 6, no, or ?")
    an.add_argument("--words", action="append", default=[], metavar="ID=TEXT",
                    help="the owner's own words that release a held stay, as they wrote them")
    an.add_argument("--out", action="append", default=[], metavar="ID=DAY",
                    help="a flight day of that stay that the owner leaves out; added to "
                         "those given before")
    an.add_argument("--in", dest="include", action="append", default=[], metavar="ID=DAY",
                    help="a day beside a jump that the owner includes; added to those given "
                         "before")
    an.add_argument("--cut", action="append", default=[], metavar="ID=cut|same",
                    help="a place between two stays: a new trip starts here, or not")
    an.add_argument("--replace", action="store_true",
                    help="the owner changed an answer they gave before; the days of --out "
                         "and --in given with it are then all of them")
    an.set_defaults(func=cmd_trips_answer)


def _series_parser(sub) -> None:
    se = sub.add_parser(
        "series",
        help="a page of unticked series items near your photos, and plans from your answers",
        description="Reads the profile and your photos, writes local files, and sends nothing.",
    )
    ssub = se.add_subparsers(dest="series_command", required=True)
    r = ssub.add_parser(
        "review", help="write the page to answer: unticked items with a photo on the ground near",
        description=(
            "Writes one page and the list behind it. You answer the page in a browser; it loads "
            "and sends nothing. Exits 3, with both files written, if a map tile could not be "
            "read and the list is not complete."
        ),
    )
    r.add_argument("--since", required=True, type=_day_arg, metavar="DATE",
                   help="YYYY-MM-DD, the first day of photos, by the photo's own clock")
    r.add_argument("--until", type=_day_arg, metavar="DATE",
                   help="YYYY-MM-DD, the last day: for a stay that is not over")
    r.add_argument("--radius", type=_km_arg, metavar="KM",
                   help="how near a photo has to be, in km, 20 at most (default: 2)")
    r.add_argument("--origin", action="append", choices=sorted(ORIGINS),
                   help="whose photos count, and may be given again (default: own-camera). "
                        "glasses: Meta glasses, through the Meta AI app, with the phone's "
                        "fix and held against your camera. Others may be somebody else's")
    r.add_argument("--spans", metavar="FILE",
                   help="JSON list of your own: dates and boxes whose photos prove nothing "
                        "(use none) or only an airport (use airports)")
    r.add_argument("--series", action="append", type=int, metavar="ID",
                   help="only this series, and may be given again (default: all on the map near)")
    r.add_argument("--library", metavar="PATH",
                   help="path to a .photoslibrary (default: the standard one)")
    r.add_argument("--no-capture-source", action="store_true",
                   help="a photo with no app recorded is not your camera's even where the "
                        "library says a camera of this iCloud account took it: for an account "
                        "that somebody else's phone or iPad was signed in to")
    r.add_argument("--out", default="review", metavar="DIR",
                   help="directory for the two files. They hold coordinates and dates")
    r.set_defaults(func=cmd_series_review)

    pl = ssub.add_parser(
        "plan", help="make the plan for one series from the list and your answers",
        description=(
            "Only items you answered 'I was there' to become ticks. One series per plan; it is "
            "read, checked and applied like any other plan."
        ),
    )
    pl.add_argument("manifest", metavar="MANIFEST", help="the .json that `review` wrote")
    pl.add_argument("answers", metavar="ANSWERS",
                    help="the answers file: the one the page saved, or `series answer` wrote")
    nm = ssub.add_parser(
        "named", help="make the plan for one item you name yourself",
        description=(
            "For a place you remember without being asked. The name has to be the catalogue's, "
            "letter for letter. The words are your own words, kept as you said them. The tool "
            "never proposes a name or a word, and does not say what is near."
        ),
    )
    nm.add_argument("--name", required=True, help="the item's exact name in the catalogue")
    nm.add_argument("--said", required=True, help="what you remember, in your own words")
    for q, func in ((pl, cmd_series_plan), (nm, cmd_series_named)):
        q.add_argument("--series", required=True, type=int, metavar="ID")
        q.add_argument("--plan", metavar="FILE",
                       help="where to write it (default: plan-series-<ID>.json); an existing "
                            "file is never replaced")
        q.set_defaults(func=func)

    ak = ssub.add_parser(
        "ask", help="print the items that still take an answer, to ask in a conversation",
        description=("The page as text: every item with a photo of yours near it that has no "
                     "answer yet, with what the page shows of it. Nothing is suggested and "
                     "nothing is written."),
    )
    ak.add_argument("manifest", metavar="MANIFEST", help="the .json that `review` wrote")
    ak.add_argument("--answers", metavar="FILE",
                    help="an answers file: what it answers is left out, and counted")
    ak.add_argument("--series", type=int, metavar="ID", help="one series only")
    ak.add_argument("--json", action="store_true", help="the same, as JSON")
    ak.set_defaults(func=cmd_series_ask)

    an = ssub.add_parser(
        "answer", help="write answers the owner gave in a conversation into the answers file",
        description=("Records the owner's own answers, with their reply word for word beside "
                     "them, in the file that `series plan` reads. y is 'I was there', n 'I was "
                     "not there', q 'I don't remember'. It answers nothing itself."),
    )
    an.add_argument("manifest", metavar="MANIFEST", help="the .json that `review` wrote")
    an.add_argument("answers", metavar="ANSWERS", help="the answers file; made if not there")
    an.add_argument("--said", required=True, metavar="TEXT",
                    help="the owner's reply, exactly as they wrote it")
    an.add_argument("--item", action="append", default=[], metavar="SERIES:ITEM=y|n|q",
                    help="an item and the owner's answer to it")
    an.add_argument("--replace", action="store_true",
                    help="the owner changed an answer they gave before")
    an.set_defaults(func=cmd_series_answer)


class _Parser(argparse.ArgumentParser):
    def error(self, message):
        super().error(_shown(message))  # it says what was typed


def build_parser() -> argparse.ArgumentParser:
    p = _Parser(
        prog="wanderfill",
        description="Import your location history into NomadMania. Unofficial, unaffiliated.",
        epilog=(
            "Token comes from NM_TOKEN. Nothing leaves the profile except through "
            "`delete`, and through `sync-header`, where the server replaces one trip and its "
            "visits by new ones: one id per run, with --confirm."
        ),
    )
    p.add_argument("--version", action="version", version=f"wanderfill {__version__}")
    sub = p.add_subparsers(dest="command", required=True)

    sub.add_parser("whoami", help="check the token and show the account").set_defaults(
        func=cmd_whoami
    )

    e = sub.add_parser("export", help="read-only dump of the profile")
    e.add_argument("--out", help="write here instead of stdout")
    e.add_argument("--full", action="store_true", help="include every visit record (slow)")
    e.set_defaults(func=cmd_export)

    s = sub.add_parser("sweep", help="show trip-segmentation options")
    s.add_argument("track", help="CSV/GPX/GeoJSON location history")
    s.add_argument("regions", help='JSON map of "lat,lon" -> region id')
    s.set_defaults(func=cmd_sweep)

    ev = sub.add_parser(
        "evidence",
        help="index your photo library against your claimed regions",
        description=(
            "Build a proof dossier: for every region you claim, which photos in "
            "your library can back it up, and which regions have nothing. Reads "
            "both sides, writes only local files."
        ),
    )
    _net_flags(ev)
    ev.add_argument("--out", default="evidence", help="directory for the dossier")
    ev.add_argument("--library", help="path to a .photoslibrary (default: the standard one)")
    ev.add_argument("--since", help="YYYY-MM-DD, earliest photo to consider")
    ev.add_argument("--until", help="YYYY-MM-DD, latest photo to consider")
    ev.add_argument(
        "--cache",
        default=str(DEFAULT_WORKDIR / "coords.json"),
        help="coordinate -> region cache, reused between runs and by sweep",
    )
    ev.add_argument("--exhibits", type=int, default=5, help="photos to shortlist per region")
    # The grading thresholds. Defaults are a guess about how a person travels,
    # and a wrong guess is why a region you remember well reads as thin.
    ev.add_argument("--min-shots", type=int, default=MIN_SERIAL_SHOTS,
                    help="photos needed inside the region")
    ev.add_argument("--min-days", type=int, default=MIN_SERIAL_DAYS,
                    help="days needed, on the plain route")
    ev.add_argument("--min-spread-km", type=float, default=MIN_SERIAL_SPREAD_KM,
                    help="km between the two furthest photos")
    ev.add_argument("--min-spots", type=int, default=MIN_SERIAL_SPOTS,
                    help="distinct ~1 km spots, for a region seen in one day")
    ev.add_argument("--min-hours", type=float, default=MIN_SINGLE_DAY_HOURS,
                    help="hours a single day's photos must span, so a drive-through "
                         "does not read as a visit")
    ev.add_argument("--min-small-spots", type=int, default=MIN_SMALL_SPOTS,
                    help="distinct ~110 m spots for a region too small to cross "
                         "(Vatican, Monaco, Gibraltar)")
    ev.add_argument("--small-region-km", type=float, default=SMALL_REGION_KM,
                    help="a region measuring less than this across may use the "
                         "small-region route instead of the km threshold")
    ev.add_argument("--zoom", type=int, default=10, help="tile zoom for the polygon lookup")
    ev.add_argument("--tolerance", type=float, default=0.30, help="nearest-polygon tolerance, deg")
    ev.add_argument(
        "--documents",
        help=(
            "directory of non-photo evidence, one folder per region named "
            "<region-id>-anything: bills, stamps, tickets, diary scans"
        ),
    )
    ev.add_argument(
        "--check-dates",
        action="store_true",
        help="also read your visit dates and flag regions whose photos fall outside them",
    )
    ev.add_argument(
        "--copy",
        action="store_true",
        help="copy the shortlisted originals that are on this disk into <out>/files",
    )
    ev.add_argument(
        "--no-resolve",
        action="store_true",
        help="use only the coordinate cache; do not fetch tiles",
    )
    ev.set_defaults(func=cmd_evidence)

    hs = sub.add_parser(
        "history",
        help="read-only: where was I, and when — visa forms, ESTA, tax days, absences",
        description=(
            "Answer travel-history questions from your profile and your location "
            "history, cross-checked. Writes local files only."
        ),
    )
    common = argparse.ArgumentParser(add_help=False)
    _net_flags(common)
    common.add_argument(
        "--cached", action=argparse.BooleanOptionalAction, default=None,
        help="reuse visit records from the local cache. Much less traffic, but an edit "
             "made on the website may not show. Default: on for `where`, off for the "
             "form queries (trips, check, days, absences, list)")
    common.add_argument("--track", help="CSV/GPX/GeoJSON day-level track")
    common.add_argument("--library", help="path to a .photoslibrary (default: the standard one)")
    common.add_argument("--no-photos", action="store_true", help="do not read the Photos library")
    common.add_argument("--no-profile", action="store_true", help="do not read NomadMania visits")
    common.add_argument("--bridge", type=int, default=7,
                        help="fill same-country gaps of up to N days, labelled 'bridged' (0 = off)")
    common.add_argument("--fast-kmh", type=float, default=200.0,
                        help="timed points faster than this are treated as airborne")
    common.add_argument("--territories", choices=("separate", "sovereign"),
                        help="list territories (Greenland, Canaries…) on their own, or fold "
                             "them into the sovereign (default: separate; sovereign for "
                             "days and absences)")
    common.add_argument("--out", default="history", help="directory for the output files")
    common.add_argument("--cache", default=str(DEFAULT_WORKDIR / "coords.json"))
    common.add_argument("--zoom", type=int, default=10)
    common.add_argument("--tolerance", type=float, default=0.30)
    common.add_argument("--no-resolve", action="store_true",
                        help="use only the coordinate cache; do not fetch tiles")
    window = argparse.ArgumentParser(add_help=False)
    window.add_argument("--since",
                        help="YYYY-MM-DD, YYYY, YYYY-MM, or 10y / 18m / 90d back from today")
    window.add_argument("--until",
                        help="YYYY-MM-DD, YYYY or YYYY-MM for its last day (default: today)")
    pick = argparse.ArgumentParser(add_help=False)
    pick.add_argument("--countries", help="only these: codes and groups, e.g. vwp-restricted,cu")
    pick.add_argument("--exclude", help="leave these out, e.g. eea,ch,uk,us (- subtracts)")

    hsub = hs.add_subparsers(dest="query", required=True)
    w = hsub.add_parser("where", parents=[common], help="a timeline of one period")
    w.add_argument("period", help="2024-03-01..2024-04-15, 2024-03, or 2024")
    w.add_argument("--by", choices=("region", "country"), default="region")
    t = hsub.add_parser("trips", parents=[common, window, pick],
                        help="countries with entry/exit dates (visa forms)")
    t.add_argument("--first", action="store_true", help="only the first trip to each country")
    hsub.add_parser("check", parents=[common, window, pick],
                    help="yes / no evidence for named countries (ESTA)")
    d = hsub.add_parser("days", parents=[common], help="days present per country in a tax year")
    d.add_argument("--year", type=int, help="the year the tax year starts in (default: this year)")
    d.add_argument("--tax-year", default="calendar", choices=sorted(TAX_YEAR_CHOICES))
    d.add_argument("--tax-year-start", help="MM-DD, for a tax year not in the list")
    a_ = hsub.add_parser("absences", parents=[common, window],
                         help="time away from a home country (residence, citizenship)")
    a_.add_argument("--home", help="home country code (default: your NomadMania homebase)")
    hsub.add_parser("list", parents=[common, window, pick], help="every trip, chronologically")
    hs.set_defaults(func=cmd_history)

    sh = sub.add_parser("show", help="print a plan file")
    sh.add_argument("plan")
    sh.add_argument("-v", "--verbose", action="store_true")
    sh.add_argument("--limit", type=int, default=40)
    sh.set_defaults(func=cmd_show)

    ck = sub.add_parser("check", help="read-only: is this plan still safe to apply?")
    ck.add_argument("plan")
    ck.add_argument("--workdir", default=str(DEFAULT_WORKDIR))
    ck.set_defaults(func=cmd_check)

    _series_parser(sub)
    _trips_parser(sub)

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

    d = sub.add_parser(
        "delete",
        help="undo ONE thing by id (visit, trip, region, dare, kye) — dry run unless --confirm",
        description=(
            "Removes a single thing you have identified yourself, e.g. from "
            "`wanderfill export --full` or `wanderfill state`. Never computed, never "
            "batched: one id per run. Kinds: visit (needs --region), trip (deletes the "
            "visits it owns too), region (every visit on it), dare, kye."
        ),
    )
    d.add_argument("kind", choices=["visit", "trip", "region", "dare", "kye"])
    d.add_argument("id", type=int, help="visit id, trip id, region id, DARE area id or KYE qid")
    d.add_argument("--region", type=int, help="for kind=visit: the region the visit is on")
    d.add_argument("--confirm", action="store_true", help="actually send it (needs --reason)")
    d.add_argument("--reason", help="why this is wrong; written into the deletion journal")
    d.add_argument("--all-visits", action="store_true",
                   help="region: acknowledge that every visit on the region goes")
    d.add_argument("--allow-trip-owned", action="store_true",
                   help="visit/region: proceed even if a visit belongs to a trip "
                        "(it leaves the trip too)")
    d.add_argument("--workdir", default=str(DEFAULT_WORKDIR))
    d.set_defaults(func=cmd_delete)

    y = sub.add_parser(
        "sync-header",
        help="widen ONE trip's dates to span its regions — dry run unless --confirm",
        description=(
            "Moving a visit of a trip leaves the trip's own dates behind. This saves the one "
            "trip you name again with dates that span its regions. The server deletes the trip "
            "and its visits and creates new ones, so every id in it changes; it only ever "
            "widens, and refuses anything it would lose. One trip per run, never a plan op."
        ),
    )
    y.add_argument("trip_id", type=int, help="the trip, e.g. from `wanderfill export --full`")
    y.add_argument("--confirm", action="store_true", help="actually send it (needs --reason)")
    y.add_argument("--reason", help="why; written into the deletion journal")
    y.add_argument("--workdir", default=str(DEFAULT_WORKDIR))
    y.set_defaults(func=cmd_sync_header)

    a = sub.add_parser("apply", help="execute a plan file")
    a.add_argument("plan")
    a.add_argument("--confirm", action="store_true", help="actually write")
    a.add_argument("--max-writes", type=int, default=200)
    a.add_argument("--workdir", default=str(DEFAULT_WORKDIR))
    a.set_defaults(func=cmd_apply)

    return p


def _print_error(exc: Exception, args) -> None:
    """Lines of its own are in it, and names of files, which are to make none."""
    text = str(exc)
    for part in _broken_names(args):
        text = text.replace(part, _shown(part))
    print("error: " + "\n".join(_shown(line) for line in text.split("\n")), file=sys.stderr)


def _broken_names(args) -> list[str]:
    """The names with a line break in them, longest first, of the paths this command was given.

    By their parts, which are the same in a path that was made absolute.
    """
    given = [x for v in vars(args).values() for x in (v if isinstance(v, (list, tuple)) else [v])]
    parts = {part for x in (*given, Path.cwd()) if isinstance(x, (str, Path))
             for part in str(x).split("/") if "\n" in part}
    return sorted(parts, key=len, reverse=True)


def main(argv=None) -> int:
    args = build_parser().parse_args(argv)
    args.argv = list(argv) if argv is not None else sys.argv[1:]
    try:
        return args.func(args)
    except PlanInvalid as exc:  # a file that is not a plan, or a plan that is not valid
        _print_error(exc, args)
        return 1
    except WanderfillError as exc:
        _print_error(exc, args)
        return 2
    except KeyboardInterrupt:
        print("\ninterrupted", file=sys.stderr)
        return 130
    finally:
        # What the run cost on the wire, and what came from the cache instead.
        # Printed even on failure: on a slow link "how far did it get" matters.
        for c in _CLIENTS:
            for note in (c.cache.notes if c.cache else []):
                print(note, file=sys.stderr)
            if hasattr(c.t, "traffic") and c.t.traffic.requests:
                print(c.t.traffic.summary(), file=sys.stderr)
        _CLIENTS.clear()


if __name__ == "__main__":
    raise SystemExit(main())
