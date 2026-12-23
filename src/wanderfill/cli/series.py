"""The series commands: review, ask, answer, plan and named, and their parser.

``review`` reads the profile, the library and the map tiles, and writes a page and the list
behind it; ``ask`` and ``answer`` read the list and keep the owner's replies in a local
answers file. ``plan`` and ``named`` write a plan file, one series each, and send
nothing: a tick goes to the server only through ``apply``. Nothing is offered that no
photo on the ground shows, and nothing here picks a radius for the owner.
"""

from __future__ import annotations

import json
from pathlib import Path

from ..api.errors import WanderfillError
from ..sources.photos_app import ORIGINS
from . import common
from .common import (
    AGAINST_CAMERA,
    _check_dates,
    _day_arg,
    _exit_two,
    _km_arg,
    _map_errors,
    _n,
    _new_plan_path,
    _now,
    _print_paths,
    _progress_printer,
    _write_pair,
    _write_plan,
)
from .photos import _graded, _print_camera_devices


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

    c = common._client(args)  # no cache: what is ticked has to be what is ticked now

    _, assets, _, shots, other = _graded(
        args, origins, hint="--origin own-camera --origin glasses", spans=spans, speeds=speeds,
        since=args.since, until=args.until)
    _print_camera_devices(assets, args.since, args.until)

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
    print("\nNothing was sent. Answer it yourself on the page: open it in a browser, and it "
          "downloads series-answers.json. (Or in a conversation, if you ask for it: `series ask` "
          "prints the questions and `series answer` keeps your replies.)")
    return 3 if unread else 0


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
        MAX_ANSWERS_BYTES,
        Manifest,
        plan_for_series,
        read_answers_said,
        shown,
        yes_items,
    )

    path = _new_plan_path(args, f"plan-series-{args.series}.json")
    manifest = Manifest.load(args.manifest)
    answers, sha256, said = read_answers_said(args.answers, manifest)
    common.say_saved(args.answers, sha256, limit=MAX_ANSWERS_BYTES, one="item", many="items")
    c = common._client(args)
    plan = plan_for_series(manifest, answers, args.series, c, answers_sha256=sha256,
                           said=said, incomplete_ok=args.incomplete_ok)
    planned = {op.item for op in plan.ops}
    for item in yes_items(manifest, answers, args.series):
        if item.item not in planned:
            print(f"already ticked, left out: {shown(item.name, '(no name)')} ({item.item})")
    if manifest.coverage["tiles_unread"]:
        print(f"The list was incomplete: {_n(manifest.coverage['tiles_unread'], 'map tile')} "
              "could not be read when it was made. The owner chose to plan from it "
              "(--incomplete-ok), and the plan says so.")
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
    plan = plan_for_named(args.series, args.name, args.said, common._client(args))
    if not plan.ops:
        print(f"{shown(args.name)} is already ticked in series {args.series}. "
              "No plan was written.")
        return 0
    return _write_series_plan(path, plan, args.series)


def _write_series_plan(path: Path, plan, series: int) -> int:
    _write_plan(path, plan, f"{len(plan.ops)} tick(s) in series {series}")
    print("one series; read it with `show -v`, then `check`")
    return 0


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
    r.add_argument("--no-fresh-airdrop", action="store_true",
                   help="a photo AirDropped within a minute of being taken is not yours: by "
                        "default it counts, since AirDrop works only within a few metres")
    r.add_argument("--out", default="review", metavar="DIR",
                   help="directory for the two files. They hold coordinates and dates")
    r.set_defaults(func=cmd_series_review)

    pl = ssub.add_parser(
        "plan", help="make the plan for one series from the list and your answers",
        description=(
            "Only items you answered 'I was there' to become ticks. One series per plan; it is "
            "read, checked and applied like any other plan."
        ),
        # Consent is the whole flag: `--incomplete` or `--i` is not --incomplete-ok.
        allow_abbrev=False,
    )
    pl.add_argument("manifest", metavar="MANIFEST", help="the .json that `review` wrote")
    pl.add_argument("answers", metavar="ANSWERS",
                    help="the answers file: the one the page saved, or `series answer` wrote")
    pl.add_argument("--incomplete-ok", action="store_true",
                    help="plan from a list made with map tiles it could not read. Only when "
                         "the owner, told so, chooses it; the plan records it")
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
