"""Reports for the owner to read: evidence, history and sweep.

All three only read; nothing here sends a write. ``evidence`` and ``history`` are two of
the three commands that may read through the cache (``common._client(args,
cached=True)``), and they write their reports into local files. ``_resolve_coords``
places coordinates in regions for both, with a cache of its own (``--cache``), and asks
the geocoder with ``share=0`` only, through the client.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import sys
from pathlib import Path

from ..api.cache import VISITS_MAX_AGE
from ..api.client import NomadMania, YearOnly
from ..evidence import (
    MIN_SERIAL_DAYS,
    MIN_SERIAL_SHOTS,
    MIN_SERIAL_SPOTS,
    MIN_SERIAL_SPREAD_KM,
    MIN_SINGLE_DAY_HOURS,
    MIN_SMALL_SPOTS,
    SMALL_REGION_KM,
)
from . import common
from .common import _net_flags

# Kept here rather than imported so ``--help`` does not load the history module.
TAX_YEAR_CHOICES = (
    "calendar", "uk", "au", "nz", "in", "za", "us", "es", "pt", "de", "fr", "it", "nl",
)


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
        exhibit_origins,
        render_applescript,
        render_json,
        render_markdown,
        slug,
    )
    from ..geo.resolve import (
        RegionResolver,
        small_regions,
    )
    from ..sources.photos_app import DEFAULT_LIBRARY, PhotosAppSource, camera_devices
    from .photos import _print_camera_devices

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

    c = common._client(args, cached=True)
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
    _print_camera_devices(assets)  # already only the dates asked for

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
        cameras=camera_devices(assets),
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
    if origins := exhibit_origins(dossier):
        # Every origin is graded; each exhibit names its own in index.md and evidence.json.
        print("exhibits by origin: " + ", ".join(f"{o} {n}" for o, n in origins))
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
    c = common._client(args, cached=True)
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


def add_reports(sub) -> None:
    """The subcommands sweep, evidence and history, in the place build_parser gives them."""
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
        default=str(common.DEFAULT_WORKDIR / "coords.json"),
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
    shared = argparse.ArgumentParser(add_help=False)
    _net_flags(shared)
    shared.add_argument(
        "--cached", action=argparse.BooleanOptionalAction, default=None,
        help="reuse visit records from the local cache. Much less traffic, but an edit "
             "made on the website may not show. Default: on for `where`, off for the "
             "form queries (trips, check, days, absences, list)")
    shared.add_argument("--track", help="CSV/GPX/GeoJSON day-level track")
    shared.add_argument("--library", help="path to a .photoslibrary (default: the standard one)")
    shared.add_argument("--no-photos", action="store_true", help="do not read the Photos library")
    shared.add_argument("--no-profile", action="store_true", help="do not read NomadMania visits")
    shared.add_argument("--bridge", type=int, default=7,
                        help="fill same-country gaps of up to N days, labelled 'bridged' (0 = off)")
    shared.add_argument("--fast-kmh", type=float, default=200.0,
                        help="timed points faster than this are treated as airborne")
    shared.add_argument("--territories", choices=("separate", "sovereign"),
                        help="list territories (Greenland, Canaries…) on their own, or fold "
                             "them into the sovereign (default: separate; sovereign for "
                             "days and absences)")
    shared.add_argument("--out", default="history", help="directory for the output files")
    shared.add_argument("--cache", default=str(common.DEFAULT_WORKDIR / "coords.json"))
    shared.add_argument("--zoom", type=int, default=10)
    shared.add_argument("--tolerance", type=float, default=0.30)
    shared.add_argument("--no-resolve", action="store_true",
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
    w = hsub.add_parser("where", parents=[shared], help="a timeline of one period")
    w.add_argument("period", help="2024-03-01..2024-04-15, 2024-03, or 2024")
    w.add_argument("--by", choices=("region", "country"), default="region")
    t = hsub.add_parser("trips", parents=[shared, window, pick],
                        help="countries with entry/exit dates (visa forms)")
    t.add_argument("--first", action="store_true", help="only the first trip to each country")
    hsub.add_parser("check", parents=[shared, window, pick],
                    help="yes / no evidence for named countries (ESTA)")
    d = hsub.add_parser("days", parents=[shared], help="days present per country in a tax year")
    d.add_argument("--year", type=int, help="the year the tax year starts in (default: this year)")
    d.add_argument("--tax-year", default="calendar", choices=sorted(TAX_YEAR_CHOICES))
    d.add_argument("--tax-year-start", help="MM-DD, for a tax year not in the list")
    a_ = hsub.add_parser("absences", parents=[shared, window],
                         help="time away from a home country (residence, citizenship)")
    a_.add_argument("--home", help="home country code (default: your NomadMania homebase)")
    hsub.add_parser("list", parents=[shared, window, pick], help="every trip, chronologically")
    hs.set_defaults(func=cmd_history)
