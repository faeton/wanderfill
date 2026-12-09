"""Record phase 3 of the Swift port: sources, grading and reviews (docs/swift-rebuild.md,
section 7 and phase 3). Loaded by ``conformance.py``; it records nothing on its own.

What is recorded so far:

- ``review_fn``: the pure functions, each as ``{"fn", "args"}`` and its value or error:

  - ``grade`` and ``looks_airborne`` of ``wanderfill.grade``, the fixes as
    ``[lat, lon, day, at]`` with ``at`` the clock's ``isoformat()`` or null;
  - ``km`` and ``_decimals`` of the same module;
  - ``zone_fits`` and ``origin_of`` of ``wanderfill.sources.photos_app``.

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

from conformance_reads import Unrecordable, error_of, plain

KINDS = ("review_fn",)
PER_FN = 400

# What nearly every review calls on the way to something else. A test that reaches one of
# these has not been covered by it: the parity report counts a Python test as reached when
# any of its inputs is a Swift fixture, and 269 tests of trips and series would count for
# passing a photo's clock through ``zone_fits``. Their inputs are recorded all the same,
# and named only for the tests that are about them (``tests/test_grade.py``).
HELPERS = frozenset({"zone_fits", "origin_of", "km", "decimals"})
ABOUT_HELPERS = "tests/test_grade.py"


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


def run(name: str, value: dict):
    """``(given, out)`` for one captured input."""
    from wanderfill import grade as g
    from wanderfill.sources import photos_app as pa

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
        else:
            raise KeyError(fn)
        return value, {"value": plain(out)}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, error_of(exc)


def install(rec, wrap) -> None:
    """Wrap what phase 3 records. ``wrap(original, before)`` is conformance.py's."""
    from wanderfill import grade as g
    from wanderfill.sources import photos_app as pa

    counts: dict[str, int] = {}

    def few(fn: str, args) -> None:
        try:
            value = {"fn": fn, "args": plain(args)}
        except Unrecordable:
            return
        digest = hashlib.sha256(json.dumps(value).encode()).hexdigest()
        seen = rec.inputs.get("review_fn", {})
        if digest not in seen:
            if counts.get(fn, 0) >= PER_FN:
                return
            counts[fn] = counts.get(fn, 0) + 1
        test = rec.test
        if fn in HELPERS and not (test or "").startswith(ABOUT_HELPERS):
            rec.test = None
        try:
            rec.add("review_fn", value)
        finally:
            rec.test = test

    def finite(*xs) -> bool:
        return all(isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)
                   for x in xs)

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
