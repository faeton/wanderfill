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

KINDS = ("review_fn", "track_file")
PER_FN = 400
ROOT = "/conformance-root"

# What nearly every review calls on the way to something else. A test that reaches one of
# these has not been covered by it: the parity report counts a Python test as reached when
# any of its inputs is a Swift fixture, and 269 tests of trips and series would count for
# passing a photo's clock through ``zone_fits``, or for reading a track on the way to a
# list. Their inputs are recorded all the same, up to ``PER_FN`` of each, and named only
# for the tests that are about them, whose inputs are all kept.
_GRADE = ("tests/test_grade.py",)
_TRACKS = ("tests/test_tracks.py",)
_NAMES = (*_TRACKS, "tests/test_quirks.py::test_fold_", "tests/test_quirks.py::test_components_")
ABOUT = {
    "zone_fits": _GRADE, "origin_of": _GRADE, "km": _GRADE, "decimals": _GRADE,
    "as_date": _TRACKS, "fold": _NAMES, "components": _NAMES,
    "load": (*_TRACKS,
             "tests/test_trips_cli.py::test_what_the_other_readers_give_is_what_it_was"),
    "load_every": _TRACKS,
}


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


def run(name: str, value: dict, tmp: Path):
    """``(given, out)`` for one captured input. ``tmp`` is where a file can be put."""
    from wanderfill import grade as g
    from wanderfill.sources import files, normalize
    from wanderfill.sources import photos_app as pa

    if name == "track_file":
        return _track(value, tmp)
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
    # A file that cannot be read raises here, which `wrap` swallows: it is not recorded.
    wrap(files.load, lambda path: track("load", path))
    wrap(files.load_every, lambda path: track("load_every", path))
