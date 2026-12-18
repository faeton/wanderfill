"""Writes the made-up lists the review cards are tested on, through the Python package.

    PYTHONPATH=src python3 apple/App/WanderfillTests/ReviewLists/make-lists.py

Every name, region id and day here is invented (the year 2031, as the core's own fixtures
use); no list of anybody's is read. The lists are made by the package's own classes, so a
list that the package would refuse is refused here, and written with ``save`` as `trips
review` and `series review` write theirs.

- ``trips.json``: four stays and the three places between them: a stay with a flight day at
  each end, one with a day beside a jump that may be included, a held brief stay that "1"
  answers by itself, and a held stay that may not be over, after a gap.
- ``trips-long.json``: 22 one-day stays and the 21 places between them, for the long-list
  notice (over about twenty questions).
- ``series.json``: one series of four items, with the marks thin, conflict, one spot and fast.
"""

from __future__ import annotations

import datetime as dt
import itertools
import json
from pathlib import Path

from wanderfill.plan.review import Manifest, _candidate_of
from wanderfill.plan.trip_list import TripList, _boundary_of, _run_of, _sweep_of

HERE = Path(__file__).resolve().parent
CREATED = "2031-06-01T00:00:00+00:00"
PARAMS = {
    "since": "2031-05-01", "until": None, "gap_days": 2,
    "speeds": {"fast_kmh": 150.0, "min_leg_km": 1.0, "impossible_kmh": 1200.0,
               "impossible_km": 100.0, "burst_minutes": 10.0},
    "spans": False, "flight_days": True,
}
LEFT_OUT = {k: 0 for k in ("other_origin", "no_place", "no_utc", "span_none", "conflict", "fast",
                           "span_airports", "unread", "stale", "nowhere", "nearest", "edge",
                           "clock")}


def run(region, name, first, last, days, photos, reasons=(), status="offered", flight=(),
        flight_photos=(), jump=(), jump_photos=(), includable=(), silent=()):
    return {
        "region": region, "name": name, "first": first, "last": last, "days": list(days),
        "silent": list(silent), "photos": photos,
        "first_photo": {"at": f"{days[0]}T09:00:00", "zone": -21600},
        "last_photo": {"at": f"{days[-1]}T{'09:10' if photos < 4 else '18:00'}:00",
                       "zone": -21600},
        "start": f"{days[0]}T15:00:00+00:00",
        "end": f"{days[-1]}T{'15:10' if photos < 4 else '23:59'}:00+00:00",
        "evidence": "serial" if photos >= 4 else "thin",
        "flags": [] if photos >= 4 else ["evidence thin"], "reasons": list(reasons),
        "status": status, "flight": list(flight), "flight_photos": [list(p) for p in flight_photos],
        "jump": list(jump), "jump_photos": list(jump_photos), "includable": list(includable),
    }


def edge(a, b, suggestions=()):
    return {"before": f"{a['region']}:{a['first']}:{a['last']}",
            "after": f"{b['region']}:{b['first']}:{b['last']}",
            "suggestions": list(suggestions), "forced": False}


def trip_list(runs, edges, sweep):
    raw = {
        "created": CREATED, "format": 1, "account": 1, "params": PARAMS,
        "sources": [{"kind": "photos", "label": "made-up", "sha256": None,
                     "first": runs[0]["days"][0], "last": runs[-1]["days"][-1],
                     "count": sum(r["photos"] for r in runs), "skipped": 0}],
        "no_track": True, "coverage": {"tiles_read": 9, "tiles_unread": 0, "unread_photos": 0},
        "left_out": LEFT_OUT, "visits": {str(r["region"]): [] for r in runs}, "trips": [],
        "sweep": [_sweep_of(s, f"sweep[{i}]") for i, s in enumerate(sweep)],
        "runs": [_run_of(r, f"runs[{i}]") for i, r in enumerate(runs)],
        "boundaries": [_boundary_of(b, f"boundaries[{i}]") for i, b in enumerate(edges)],
    }
    return TripList(**raw)


def trips():
    a = run(901, "Aldmoor", "2031-05-01", "2031-05-05",
            ["2031-05-02", "2031-05-03", "2031-05-04"], 6,
            flight=["2031-05-01", "2031-05-05"], flight_photos=[[2, 0], [2, 1]])
    b = run(902, "Berrow", "2031-05-06", "2031-05-07", ["2031-05-06", "2031-05-07"], 5,
            jump=["2031-05-08"], jump_photos=[2], includable=["2031-05-08"])
    c = run(903, "Cinderfell", "2031-05-09", "2031-05-09", ["2031-05-09"], 3,
            reasons=["brief: every photo is within 15 minutes"], status="held")
    d = run(904, "Dunmere", "2031-05-16", "2031-05-17", ["2031-05-16", "2031-05-17"], 4,
            reasons=["open: no photo on a later day shows you in another region"],
            status="held")
    edges = [edge(a, b, ["fast: a photo between them was taken at speed"]), edge(b, c),
             edge(c, d, ["gap: nothing from 2031-05-09 to 2031-05-16"])]
    sweep = [{"gap_days": g, "runs": 4, "suggested": 2, "held": 2} for g in (1, 2, 3, 5)]
    return trip_list([a, b, c, d], edges, sweep)


def trips_long():
    runs = []
    for n in range(22):
        day = (dt.date(2031, 7, 1) + dt.timedelta(days=2 * n)).isoformat()
        runs.append(run(950 + n, f"Stay {n + 1}", day, day, [day], 5))
    edges = [edge(a, b) for a, b in itertools.pairwise(runs)]
    sweep = [{"gap_days": g, "runs": 22, "suggested": 0, "held": 0} for g in (1, 2, 3, 5)]
    return trip_list(runs, edges, sweep)


def series():
    base = {"series": 922, "series_name": "Made-up Towers", "lat": -27.1, "lon": -109.4,
            "km": 0.5, "at": "2031-05-03T14:05:09", "photos": 3, "days": 2,
            "origins": ["own-camera"], "fast_near": 0, "conflict": False, "thin": False,
            "one_spot": False}
    rows = [
        {**base, "item": 1, "name": "Glass Hall"},
        {**base, "item": 2, "name": "Tin Bridge", "km": 1.234, "photos": 1, "days": 1,
         "fast_near": 2, "conflict": True, "thin": True, "lat": -27.11},
        {**base, "item": 3, "name": "Paper Mill", "lon": -109.41},
        {**base, "item": 4, "name": "Salt Tower", "one_spot": True, "lat": -27.12},
    ]
    return Manifest(
        account=1, created=CREATED,
        params={"since": "2031-05-01", "until": "2031-05-31", "radius_km": 2.0,
                "origins": ["own-camera"], "skip": [], "speeds": PARAMS["speeds"]},
        coverage={"tiles_read": 4, "tiles_unread": 0, "recall": {}},
        left_out={"fast": 2, "conflict": 0, "span_none": 0, "span_airports": 0, "after_until": 0,
                  "no_utc": 0},
        candidates=[_candidate_of(r, f"candidates[{i}]") for i, r in enumerate(rows)])


if __name__ == "__main__":
    for name, made in (("trips.json", trips()), ("trips-long.json", trips_long()),
                       ("series.json", series())):
        made.save(HERE / name)
        # Read back as the CLI reads a list, so a list it would refuse is not kept.
        (TripList if name.startswith("trips") else Manifest).load(HERE / name)
        print(name, json.loads((HERE / name).read_text())["sha256"][:12])
