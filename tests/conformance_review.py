"""Record phase 3 of the Swift port: sources, grading and reviews (docs/swift-rebuild.md,
section 7 and phase 3). Loaded by ``conformance.py``; it records nothing on its own.

What is recorded so far:

- ``review_fn``: the pure functions, each as ``{"fn", "args"}`` and its value or error:

  - ``grade`` and ``looks_airborne`` of ``wanderfill.grade``, the fixes as
    ``[lat, lon, day, at]`` with ``at`` the clock's ``isoformat()`` or null;
  - ``km`` and ``_decimals`` of the same module;
  - ``zone_fits`` and ``origin_of`` of ``wanderfill.sources.photos_app``;
  - ``as_date`` (``_as_date`` of ``wanderfill.sources.files``), its one argument a string
    or null, and the day's ``isoformat()`` or null;
  - ``fold`` and ``components`` of ``wanderfill.sources.normalize``.

- ``track_file``: ``load`` or ``load_every`` of ``wanderfill.sources.files`` on one file,
  as ``{"fn", "name", "bytes" or "gzip"}``. Run again on the same bytes under the same
  name, in a directory shown as ``/conformance-root``: the track as
  ``{"points": [[date, lat, lon, place, country, source, weight], ...], "origin",
  "skipped"}``, or the error. An error is ``accidental`` unless it is a ``ValueError``
  that ``files.py`` raises itself (no parser for the name, or a CSV without its three
  columns): Swift has to fail on the same file with an error of the same type, and its
  words are held to Python's only where Python chose them.

- ``evidence``: ``wanderfill.evidence``, as ``{"fn", ...}``: ``grade`` (shots, rules,
  small), ``diameter_km`` (shots, cap), ``choose_exhibits`` (shots, limit, and the uuids
  whose original is on the disk), and the three renderings of a dossier, ``markdown``,
  ``json`` and ``applescript`` (the dossier whole, and ``destination`` for the script).
  A photo is ``{uuid, taken, lat, lon, directory, filename, original_name, place, selfie,
  favorite, video}``, a shot that and ``region``, ``near_boundary``, ``distance_deg``.
  Which originals are on the disk is recorded, not looked for again: replayed, ``on_disk``
  answers from the list. A library under a temporary directory is shown as
  ``/conformance-root/library``.

- ``review_shots``: the photo grading of ``wanderfill.plan.review``, as ``{"fn", ...}``:
  ``grade_shots`` and ``grade_by_origin`` (photos, spans, dates, speeds), ``left_out``,
  ``carry_frozen``, ``nearest_in_time``, ``too_fast``, and ``load_spans`` on one file's
  bytes. A photo is ``{uuid, taken, taken_utc, zone, lat, lon, importer, captured}``, its
  origin worked out from the last two as Python does; a shot is its fields.

Two kinds of input are left out. A list of fixes that is not a list (a generator would be
used up by being looked at). And fixes whose clocks are some with a zone and some without:
Python cannot order those and raises, and Swift's moments have no such difference to
raise over. Fixes that all carry a zone are recorded as the same instants in UTC, which
orders and times them identically.
"""

from __future__ import annotations

import datetime as dt
import hashlib
import json
import math
import traceback
from pathlib import Path

from conformance_reads import Unrecordable, error_of, plain

KINDS = ("review_fn", "track_file", "evidence", "review_shots")
PER_FN = 400
ROOT = "/conformance-root"
LIBRARY = ROOT + "/library"

# What nearly every review calls on the way to something else. A test that reaches one of
# these has not been covered by it: the parity report counts a Python test as reached when
# any of its inputs is a Swift fixture, and 269 tests of trips and series would count for
# passing a photo's clock through ``zone_fits``, or for reading a track on the way to a
# list. Their inputs are recorded all the same, up to ``PER_FN`` of each, and named only
# for the tests that are about them, whose inputs are all kept.
_GRADE = ("tests/test_grade.py",)
_TRACKS = ("tests/test_tracks.py",)
_EVIDENCE = ("tests/test_evidence.py",)
_SHOTS = ("tests/test_review.py",)
_NAMES = (*_TRACKS, "tests/test_quirks.py::test_fold_", "tests/test_quirks.py::test_components_")
ABOUT = {
    "zone_fits": _GRADE, "origin_of": _GRADE, "km": _GRADE, "decimals": _GRADE,
    "as_date": _TRACKS, "fold": _NAMES, "components": _NAMES,
    "load": (*_TRACKS,
             "tests/test_trips_cli.py::test_what_the_other_readers_give_is_what_it_was"),
    "load_every": _TRACKS,
    # The trips review grades every run: only the tests about evidence are covered by it.
    # Named with their kind: `grade` alone is `wanderfill.grade.grade`.
    "evidence:grade": _EVIDENCE, "evidence:diameter_km": _EVIDENCE,
    "evidence:choose_exhibits": _EVIDENCE,
    **{f"review_shots:{fn}": _SHOTS for fn in (
        "grade_shots", "grade_by_origin", "left_out", "carry_frozen", "nearest_in_time",
        "too_fast")},
}


def _unrecordable():
    raise Unrecordable


def _track_error(exc: BaseException, tmp: Path) -> dict:
    """The error of a track file. ``files.py`` raises a plain ``ValueError`` in its own
    words in two places; anything else is Python falling over the file."""
    out = {"error": type(exc).__name__, "message": str(exc).replace(str(tmp), ROOT)}
    last = traceback.extract_tb(exc.__traceback__)[-1]
    ours = (type(exc) is ValueError and last.filename.endswith("files.py")
            and (last.line or "").startswith("raise "))
    if not ours:
        out["accidental"] = True
    return out


def _track(value: dict, tmp: Path):
    from conformance import unpack

    from wanderfill.sources import files

    path = tmp / value["name"]
    path.write_bytes(unpack(value))
    try:
        track = {"load": files.load, "load_every": files.load_every}[value["fn"]](path)
        return value, {"value": plain({
            "points": [[p.date.isoformat(), p.lat, p.lon, p.place, p.country, p.source,
                        p.weight] for p in track.points],
            "origin": track.origin.replace(str(tmp), ROOT), "skipped": track.skipped})}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, _track_error(exc, tmp)
    finally:
        path.unlink()


def _fixes(fixes) -> list:
    if not isinstance(fixes, (list, tuple)):
        raise Unrecordable
    clocks = [f.at for f in fixes if f.at is not None]
    aware = [c for c in clocks if c.tzinfo is not None]
    if aware and len(aware) != len(clocks):
        raise Unrecordable
    out = []
    for f in fixes:
        if not (math.isfinite(f.lat) and math.isfinite(f.lon)):
            raise Unrecordable
        at = f.at
        if at is not None and at.tzinfo is not None:
            at = at.astimezone(dt.timezone.utc).replace(tzinfo=None)
        out.append([f.lat, f.lon, f.day.isoformat(), None if at is None else at.isoformat()])
    return out


def _rebuilt(rows: list) -> list:
    from wanderfill.grade import Fix

    return [Fix(lat, lon, dt.date.fromisoformat(day),
                None if at is None else dt.datetime.fromisoformat(at))
            for lat, lon, day, at in rows]


def _asset(a) -> dict:
    if not (math.isfinite(a.lat) and math.isfinite(a.lon)):
        raise Unrecordable
    return {"uuid": a.uuid, "taken": a.taken.isoformat(), "lat": a.lat, "lon": a.lon,
            "directory": a.directory, "filename": a.filename,
            "original_name": a.original_name, "place": a.place, "selfie": bool(a.selfie),
            "favorite": bool(a.favorite), "video": bool(a.video)}


def _shot(s) -> dict:
    if not math.isfinite(s.distance_deg):
        raise Unrecordable
    return {**_asset(s.asset), "region": s.region, "near_boundary": bool(s.near_boundary),
            "distance_deg": s.distance_deg}


def _shots(shots) -> list:
    if not isinstance(shots, (list, tuple)):
        raise Unrecordable
    return [_shot(s) for s in shots]


def _rules(r) -> dict:
    return {"shots": r.shots, "days": r.days, "spread_km": r.spread_km, "spots": r.spots,
            "single_day_hours": r.single_day_hours, "small_spots": r.small_spots}


def _on_disk(shots, library) -> list:
    if library is None:
        return []
    return sorted({s.asset.uuid for s in shots if s.asset.on_disk(library)})


def _shown(library: str) -> str:
    """A library in a temporary directory is shown under the conformance root."""
    import tempfile
    tmp = tempfile.gettempdir()
    return LIBRARY if library.startswith(tmp) or "pytest-of-" in library else library


def _dossier(d) -> dict:
    regions = []
    for r in d.regions:
        regions.append({
            "region": r.region, "name": r.name, "claimed": bool(r.claimed),
            "shots": _shots(r.shots), "exhibits": [s.asset.uuid for s in r.exhibits],
            "visit_windows": [[a.isoformat(), b.isoformat()] for a, b in r.visit_windows],
            "rules": _rules(r.rules), "small": bool(r.small), "documents": list(r.documents)})
    shots = [s for r in d.regions for s in r.shots]
    return {"account": d.account, "library": _shown(str(d.library)), "regions": regions,
            "rules": _rules(d.rules), "generated": d.generated, "params": plain(d.params),
            "assets_seen": d.assets_seen, "assets_unplaced": d.assets_unplaced,
            "assets_unread": d.assets_unread, "tiles_unread": d.tiles_unread,
            "on_disk": _on_disk(shots, d.library)}


def _rebuilt_shots(rows: list):
    from wanderfill.evidence import Shot
    from wanderfill.sources.photos_app import PhotoAsset

    return [Shot(PhotoAsset(
        uuid=r["uuid"], taken=dt.datetime.fromisoformat(r["taken"]), lat=r["lat"],
        lon=r["lon"], directory=r["directory"], filename=r["filename"],
        original_name=r["original_name"], place=r["place"], selfie=r["selfie"],
        favorite=r["favorite"], video=r["video"]), r["region"], r["near_boundary"],
        r["distance_deg"]) for r in rows]


def _rebuilt_rules(r: dict):
    from wanderfill.evidence import Rules
    return Rules(**r)


def _rebuilt_dossier(d: dict):
    from wanderfill import evidence as ev

    regions = []
    for r in d["regions"]:
        shots = _rebuilt_shots(r["shots"])
        by = {s.asset.uuid: s for s in shots}
        regions.append(ev.RegionEvidence(
            region=r["region"], name=r["name"], claimed=r["claimed"], shots=shots,
            exhibits=[by[u] for u in r["exhibits"]],
            visit_windows=[(dt.date.fromisoformat(a), dt.date.fromisoformat(b))
                           for a, b in r["visit_windows"]],
            rules=_rebuilt_rules(r["rules"]), small=r["small"], documents=r["documents"]))
    return ev.Dossier(account=d["account"], library=d["library"], regions=regions,
                      rules=_rebuilt_rules(d["rules"]), generated=d["generated"],
                      params=d["params"], assets_seen=d["assets_seen"],
                      assets_unplaced=d["assets_unplaced"], assets_unread=d["assets_unread"],
                      tiles_unread=d["tiles_unread"])


def _evidence(value: dict):
    from unittest import mock

    from wanderfill import evidence as ev
    from wanderfill.sources.photos_app import PhotoAsset

    fn = value["fn"]
    disk = set(value.get("on_disk", value.get("dossier", {}).get("on_disk", [])))
    with mock.patch.object(PhotoAsset, "on_disk", lambda self, library: self.uuid in disk):
        try:
            if fn == "grade":
                out = ev.grade(_rebuilt_shots(value["shots"]), _rebuilt_rules(value["rules"]),
                               small=value["small"])
            elif fn == "diameter_km":
                out = ev.diameter_km(_rebuilt_shots(value["shots"]), value["cap"])
            elif fn == "choose_exhibits":
                library = LIBRARY if value["on_disk"] else None
                out = [s.asset.uuid for s in ev.choose_exhibits(
                    _rebuilt_shots(value["shots"]), value["limit"], library)]
            elif fn == "markdown":
                out = ev.render_markdown(_rebuilt_dossier(value["dossier"]))
            elif fn == "json":
                out = ev.render_json(_rebuilt_dossier(value["dossier"]))
            elif fn == "applescript":
                out = ev.render_applescript(_rebuilt_dossier(value["dossier"]),
                                            Path(value["destination"]))
            else:
                raise KeyError(fn)
            return value, {"value": plain(out)}
        except Unrecordable:
            raise
        except Exception as exc:
            return value, error_of(exc)


def _photo(a) -> dict:
    if not (math.isfinite(a.lat) and math.isfinite(a.lon)):
        raise Unrecordable
    if a.taken.tzinfo is not None:
        raise Unrecordable
    return {"uuid": a.uuid, "taken": a.taken.isoformat(), "taken_utc": _utc_text(a.taken_utc),
            "zone": a.zone, "lat": a.lat, "lon": a.lon, "importer": a.importer,
            "captured": bool(a.captured)}


def _photos(assets) -> list:
    if not isinstance(assets, (list, tuple)):
        raise Unrecordable
    _one_kind(a.taken_utc for a in assets)
    return [_photo(a) for a in assets]


def _graded(s) -> dict:
    if not (math.isfinite(s.lat) and math.isfinite(s.lon)):
        raise Unrecordable
    if s.taken.tzinfo is not None:
        raise Unrecordable
    return {"taken": s.taken.isoformat(), "taken_utc": _utc_text(s.taken_utc),
            "lat": s.lat, "lon": s.lon, "origin": s.origin, "kind": s.kind, "use": s.use,
            "late": s.late, "uuid": s.uuid, "zone": s.zone}


def _utc_text(t) -> str | None:
    """A UTC time as the clock of no zone: one with a zone is the same instant in UTC,
    which orders and times as it does. Python cannot order the two kinds together, so a
    list of both is not recorded (``_one_kind``)."""
    if t is None:
        return None
    if t.tzinfo is not None:
        t = t.astimezone(dt.timezone.utc).replace(tzinfo=None)
    return t.isoformat()


def _one_kind(clocks) -> None:
    aware = {t.tzinfo is not None for t in clocks if t is not None}
    if len(aware) > 1:
        raise Unrecordable


def _span(s) -> dict:
    return {"first": s.first.isoformat(), "last": s.last.isoformat(), "west": s.west,
            "south": s.south, "east": s.east, "north": s.north, "why": s.why, "use": s.use}


def _rebuilt_photos(rows: list):
    from wanderfill.sources.photos_app import PhotoAsset

    return [PhotoAsset(uuid=r["uuid"], taken=dt.datetime.fromisoformat(r["taken"]),
                       lat=r["lat"], lon=r["lon"], directory="", filename="",
                       importer=r["importer"], captured=r["captured"], zone=r["zone"],
                       taken_utc=None if r["taken_utc"] is None
                       else dt.datetime.fromisoformat(r["taken_utc"])) for r in rows]


def _rebuilt_graded(rows: list):
    from wanderfill.plan.review import Shot

    return [Shot(dt.datetime.fromisoformat(r["taken"]),
                 None if r["taken_utc"] is None else dt.datetime.fromisoformat(r["taken_utc"]),
                 r["lat"], r["lon"], r["origin"], r["kind"], r["use"], r["late"], r["uuid"],
                 r["zone"]) for r in rows]


def _rebuilt_spans(rows: list):
    from wanderfill.plan.review import Span

    return [Span(dt.date.fromisoformat(r["first"]), dt.date.fromisoformat(r["last"]),
                 r["west"], r["south"], r["east"], r["north"], r["why"], r["use"])
            for r in rows]


def _review_shots(value: dict, tmp: Path):
    from conformance import unpack

    from wanderfill.plan import review as rv

    fn = value["fn"]
    try:
        if fn == "grade_shots":
            out = [_graded(s) for s in rv.grade_shots(
                _rebuilt_photos(value["assets"]), _rebuilt_spans(value["spans"]),
                until=None if value["until"] is None else dt.date.fromisoformat(value["until"]),
                **value["speeds"])]
        elif fn == "grade_by_origin":
            shots, other = rv.grade_by_origin(
                _rebuilt_photos(value["assets"]), _rebuilt_spans(value["spans"]),
                value["origins"], since=dt.date.fromisoformat(value["since"]),
                until=None if value["until"] is None else dt.date.fromisoformat(value["until"]),
                **value["speeds"])
            out = {"shots": [_graded(s) for s in shots], "other": other}
        elif fn == "left_out":
            out = rv.left_out(_rebuilt_graded(value["shots"]))
        elif fn == "carry_frozen":
            out = [_graded(s) for s in rv.carry_frozen(_rebuilt_graded(value["shots"]))]
        elif fn == "nearest_in_time":
            out = rv.nearest_in_time([dt.datetime.fromisoformat(t) for t in value["times"]],
                                     dt.datetime.fromisoformat(value["at"]))
        elif fn == "too_fast":
            out = rv.too_fast(value["km"], dt.datetime.fromisoformat(value["a"]),
                              dt.datetime.fromisoformat(value["b"]), value["fast_kmh"])
        elif fn == "load_spans":
            path = tmp / "spans.json"
            path.write_bytes(unpack(value))
            try:
                out = [_span(s) for s in rv.load_spans(path)]
            except Exception as exc:
                return value, {"error": type(exc).__name__,
                               "message": str(exc).replace(str(path), ROOT + "/spans.json")}
            finally:
                path.unlink()
        else:
            raise KeyError(fn)
        return value, {"value": plain(out)}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, error_of(exc)


def run(name: str, value: dict, tmp: Path):
    """``(given, out)`` for one captured input. ``tmp`` is where a file can be put."""
    from wanderfill import grade as g
    from wanderfill.sources import files, normalize
    from wanderfill.sources import photos_app as pa

    if name == "track_file":
        return _track(value, tmp)
    if name == "evidence":
        return _evidence(value)
    if name == "review_shots":
        return _review_shots(value, tmp)
    fn, a = value["fn"], value["args"]
    try:
        if fn == "grade":
            v = g.grade(_rebuilt(a["fixes"]), fast_kmh=a["fast_kmh"],
                        lone_day_points=a["lone_day_points"], lone_day_hours=a["lone_day_hours"])
            out = {"ok": v.ok, "reason": v.reason, "days": v.days, "points": v.points,
                   "span_hours": v.span_hours, "fast_legs": v.fast_legs,
                   "timed_legs": v.timed_legs, "repeated": v.repeated}
        elif fn == "looks_airborne":
            out = list(g.looks_airborne(_rebuilt(a["fixes"]), fast_kmh=a["fast_kmh"]))
        elif fn == "km":
            out = g.km(tuple(a[0]), tuple(a[1]))
        elif fn == "decimals":
            out = g._decimals(a[0])
        elif fn == "zone_fits":
            out = pa.zone_fits(a[0], a[1])
        elif fn == "origin_of":
            out = pa.origin_of(a[0], a[1])
        elif fn == "as_date":
            day = files._as_date(a[0])
            out = None if day is None else day.isoformat()
        elif fn == "fold":
            out = normalize.fold(a[0])
        elif fn == "components":
            out = normalize.components(a[0])
        else:
            raise KeyError(fn)
        return value, {"value": plain(out)}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, error_of(exc)


def install(rec, wrap) -> None:
    """Wrap what phase 3 records. ``wrap(original, before)`` is conformance.py's."""
    from conformance import pack

    from wanderfill import grade as g
    from wanderfill.sources import files, normalize
    from wanderfill.sources import photos_app as pa

    counts: dict[str, int] = {}

    def keep(kind: str, fn: str, value) -> None:
        """Record one input of ``fn`` while fewer than ``PER_FN`` are held. For a function
        in ``ABOUT`` a test that is about it is past that limit, and the input is named for
        that test and for no other."""
        about = any((rec.test or "").startswith(t) for t in ABOUT.get(fn, ()))
        digest = hashlib.sha256(json.dumps(value).encode()).hexdigest()
        if digest not in rec.inputs.get(kind, {}):
            if counts.get(fn, 0) >= PER_FN and not about:
                return
            counts[fn] = counts.get(fn, 0) + 1
        test = rec.test
        if fn in ABOUT and not about:
            rec.test = None
        try:
            rec.add(kind, value)
        finally:
            rec.test = test

    def few(fn: str, args) -> None:
        try:
            value = {"fn": fn, "args": plain(args)}
        except Unrecordable:
            return
        keep("review_fn", fn, value)

    def finite(*xs) -> bool:
        return all(isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)
                   for x in xs)

    def text(s) -> bool:
        """A string Swift can hold: no half of a surrogate pair."""
        try:
            return type(s) is str and s.encode("utf-8") is not None
        except UnicodeEncodeError:
            return False

    def track(fn: str, path) -> None:
        keep("track_file", fn, {"fn": fn, "name": Path(path).name,
                                **pack(Path(path).read_bytes())})

    wrap(g.grade, lambda fixes, *, fast_kmh=g.FAST_KMH, lone_day_points=g.LONE_DAY_POINTS,
         lone_day_hours=g.LONE_DAY_HOURS: few("grade", {
             "fixes": _fixes(fixes), "fast_kmh": fast_kmh, "lone_day_points": lone_day_points,
             "lone_day_hours": lone_day_hours}))
    wrap(g.looks_airborne, lambda fixes, *, fast_kmh=g.FAST_KMH: few(
        "looks_airborne", {"fixes": _fixes(fixes), "fast_kmh": fast_kmh}))
    wrap(g.km, lambda a, b: finite(*a, *b) and few("km", [list(a), list(b)]))
    wrap(g._decimals, lambda x: finite(x) and few("decimals", [float(x)]))
    wrap(pa.zone_fits, lambda zone, lon: (zone is None or type(zone) is int) and finite(lon)
         and few("zone_fits", [zone, lon]))
    wrap(pa.origin_of, lambda importer, captured=False: (
        (importer is None or isinstance(importer, str))
        and (captured is None or type(captured) in (bool, int))
        and few("origin_of", [importer, captured])))
    wrap(files._as_date, lambda value: (value is None or type(value) is str)
         and few("as_date", [value]))
    wrap(normalize.fold, lambda name: text(name) and few("fold", [name]))
    wrap(normalize.components, lambda name: text(name) and few("components", [name]))
    from wanderfill import evidence as ev

    def evid(fn: str, value: dict) -> None:
        try:
            value = plain({"fn": fn, **value})
        except Unrecordable:
            return
        keep("evidence", f"evidence:{fn}", value)

    wrap(ev.grade, lambda shots, rules=ev.DEFAULT_RULES, *, small=False: evid("grade", {
        "shots": _shots(shots), "rules": _rules(rules), "small": bool(small)}))
    wrap(ev.diameter_km, lambda shots, cap=200: evid("diameter_km", {
        "shots": _shots(shots), "cap": cap}))
    wrap(ev.choose_exhibits, lambda shots, limit=5, library=None: evid("choose_exhibits", {
        "shots": _shots(shots), "limit": limit, "on_disk": _on_disk(shots, library)}))
    wrap(ev.render_markdown, lambda d: evid("markdown", {"dossier": _dossier(d)}))
    wrap(ev.render_json, lambda d: evid("json", {"dossier": _dossier(d)}))
    wrap(ev.render_applescript, lambda d, destination: evid("applescript", {
        "dossier": _dossier(d), "destination": _shown(str(destination))}))
    from wanderfill.plan import review as rv

    def shots_in(fn: str, value: dict) -> None:
        try:
            value = plain({"fn": fn, **value})
        except Unrecordable:
            return
        keep("review_shots", f"review_shots:{fn}", value)

    def day(d):
        return None if d is None else d.isoformat()

    def naive(t) -> str:
        return _utc_text(t)

    wrapped = wrap(rv.grade_shots, lambda assets, spans, *, until=None, **speeds: shots_in(
        "grade_shots", {"assets": _photos(assets), "spans": [_span(s) for s in spans],
                        "until": day(until), "speeds": speeds}))
    # `default_speeds` reads them off the function it is given.
    wrapped.__kwdefaults__ = rv.grade_shots.__wrapped__.__kwdefaults__
    wrap(rv.grade_by_origin, lambda assets, spans, origins, *, since, until=None, **speeds:
         shots_in("grade_by_origin", {
             "assets": _photos(assets), "spans": [_span(s) for s in spans],
             "origins": sorted(origins), "since": day(since), "until": day(until),
             "speeds": speeds}))
    wrap(rv.left_out, lambda shots: shots_in("left_out", {
        "shots": [_graded(s) for s in shots] if isinstance(shots, (list, tuple))
        else _unrecordable()}))
    wrap(rv.carry_frozen, lambda shots: _one_kind(s.taken_utc for s in shots) or shots_in(
        "carry_frozen", {
        "shots": [_graded(s) for s in shots]}))
    wrap(rv.nearest_in_time, lambda times, at: _one_kind([*times, at]) or shots_in(
        "nearest_in_time", {
        "times": [naive(t) for t in times], "at": naive(at)}))
    wrap(rv.too_fast, lambda km, a, b, fast_kmh: _one_kind([a, b]) or (
        finite(km, fast_kmh) and shots_in("too_fast", {
            "km": km, "a": naive(a), "b": naive(b), "fast_kmh": fast_kmh})))
    wrap(rv.load_spans, lambda path: keep("review_shots", "review_shots:load_spans", {
        "fn": "load_spans", **pack(Path(path).read_bytes())}))
    # A file that cannot be read raises here, which `wrap` swallows: it is not recorded.
    wrap(files.load, lambda path: track("load", path))
    wrap(files.load_every, lambda path: track("load_every", path))
