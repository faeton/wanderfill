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

- ``trips``: ``wanderfill.plan.trips``, as ``{"fn", ...}``: ``place`` (with every answer
  its resolver gave), ``against_camera_in``, ``find_runs``, ``judge``, ``boundaries``,
  ``group``, ``stretches``, ``in_focus``, ``sweep`` and ``regions_to_read``. An
  observation is ``{"shot", "place": [region, state]}``; a run is all its fields, its
  shots observations; a run as ``group`` sees one (``AnyRun``) only what that protocol
  has. A UTC time is written without its zone and read back as UTC.

- ``trip_list``: ``wanderfill.plan.trip_list``, as ``{"fn", ...}``: ``load`` of a list's
  bytes, ``build_list`` with all it is given, ``render_page`` of a list, ``read_answers``
  of an answers file's bytes beside its list, ``words_problem``, ``said_problem`` and
  ``left_out``. ``render_page`` keeps the data the page is filled with, the template around
  it being checked to be ``trips_page.html`` as it is. A list is given as the bytes
  ``to_json`` writes, and comes back as the
  value ``_stored`` gives, or the refusal with the file shown under the conformance root.
- ``series_list``: the rest of ``wanderfill.plan.review``, the list and the plan, as
  ``{"fn", ...}``: ``make`` (the arguments of ``Manifest``, each candidate as ``_row_of``
  gives it), ``load`` (the bytes of a file), ``page`` (``render_page`` of the list in a
  file; the page by its SHA-256), ``answers`` (``read_answers_said`` on the bytes of an
  answers file and of the list), ``plan_series`` and ``plan_named`` (the arguments, and what
  the client answered: the account, the series as ``read_series`` gave it, the snapshot,
  each null where it was not asked). Out is the list as ``to_json`` writes it, the answers
  and the replies, the plan as ``to_json`` writes it, or the error. ``created`` and the
  snapshot's time are the fixed instant of the recording; a plan's ``created`` is too.

- ``ask``: ``wanderfill.plan.trip_ask`` and ``series_ask``, as ``{"fn", ...}``:
  ``trip_questions`` and ``series_questions`` (the list's bytes and the answers so far),
  ``trip_record`` and ``series_record`` (the list's bytes, the answers file as it was or
  null, and what was given), ``pairs`` and ``days_of``. A record comes back as the answers
  it returns and the file it leaves, or the refusal with the file shown under the
  conformance root.
- ``page_dom``: a run of ``tests/trips_page_dom.js`` or ``tests/review_page_dom.js`` by a
  test, as ``{"fn": "trips" or "review", "list", "body"}``: the list the page was rendered
  from, as the bytes its file holds with ``created`` the fixed instant, and the body exactly
  as written to its file. Out is ``{"stdout", "status"}`` of node on the page Python renders
  from the recorded list; a run whose output is not what the test saw, its instants the fixed
  one as the list's are, is not recorded.
  Replayed, Swift renders the page from the same list and node runs the same harness on it.
- ``photos_library``: a reading of ``PhotosAppSource`` (``assets``, ``points`` or
  ``without_location``) as ``{"fn", "since", "until", "precision", "origins",
  "database"}``: the window as days, the origins sorted or null, and the database as it
  stood when the test read it, written down as its schema (the ``sql`` of every table and
  index, in the order they were made) and each table's rows with their rowids and every
  value's storage class (a BLOB as ``{"blob": base64}``); as ``{"raw": bytes}`` where the
  file is not a database SQLite can read, and null where there was none. A test whose
  library holds the time it ran is not recorded (``PHOTOS_UNSTABLE``).
  Not as its bytes: a database file carries the version of the SQLite that wrote it. The
  database is made again under ``/conformance-root/library`` and read by Python: out is the
  reading (a photo with all its fields and ``origin``; a point as ``[day, lat, lon,
  weight]``; a photo with no place as ``[uuid, day, origin, by_capture]``) and what the
  source learnt of the library's columns, or the error: the reader's own and SQLite's in
  their words, anything else ``accidental``. Swift makes the same database with its SQLite
  and reads it with ``PhotosLibrarySource``. ``ROUND`` is SQLite's, and SQLite 3.53 rounds
  a decimal half (1.9355) otherwise than 3.49 did: a point at such a coordinate
  depends on the SQLite linked, so the tests use exact binary halves only.

Two kinds of input are left out. A list of fixes that is not a list (a generator would be
used up by being looked at). And fixes whose clocks are some with a zone and some without:
Python cannot order those and raises, and Swift's moments have no such difference to
raise over. Fixes that all carry a zone are recorded as the same instants in UTC, which
orders and times them identically.
"""

from __future__ import annotations

import dataclasses
import datetime as dt
import hashlib
import json
import math
import re
import traceback
from collections.abc import Mapping
from pathlib import Path

from conformance_reads import Unrecordable, error_of, plain

KINDS = ("review_fn", "track_file", "evidence", "review_shots", "trips",
         "series_candidates", "trip_list", "series_list", "ask", "page_dom", "photos_library")
PER_FN = 400
# A kind whose inputs are whole libraries of photos: a test about it keeps its first
# `PER_TEST` inputs to each function, any other test adds up to `PER_FN_BOUNDED` of them,
# and an input over `MAX_INPUT` characters is not kept.
# Without this the generated tests of trips made 43,000 inputs and 290 MB, and the
# photo grading 18 MB.
BOUNDED = frozenset({"trips", "review_shots", "trip_list", "ask"})
PER_TEST = 4
PER_FN_BOUNDED = 100
MAX_INPUT = 20_000
# Photos or observations past which an input is over `MAX_INPUT` anyway: not written out to
# find that out, for a test of fifty thousand photos is timed.
MAX_ITEMS = 300
MAX_LIST_INPUT = 100_000
# Harness runs kept of each test: a test of the page runs it a few times on one list.
PER_TEST_DOM = 3
ROOT = "/conformance-root"
LIBRARY = ROOT + "/library"
GENERATED = "2026-01-01T00:00:00"
CREATED = "2026-01-01T00:00:00+00:00"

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
_TRIPS = ("tests/test_trips.py",)
_LIST = ("tests/test_trips.py", "tests/test_trips_cli.py")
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
    **{f"series_candidates:{fn}": _SHOTS for fn in (
        "harvest", "find_candidates", "count_skipped", "recall")},
    **{f"ask:{fn}": _LIST + _SHOTS for fn in (
        "trip_questions", "series_questions", "trip_record", "series_record", "pairs",
        "days_of")},
    **{f"trip_list:{fn}": _LIST for fn in (
        "load", "build_list", "render_page", "read_answers", "words_problem", "said_problem",
        "left_out")},
    **{f"series_list:{fn}": _SHOTS for fn in (
        "make", "load", "page", "answers", "plan_series", "plan_named")},
    "page_dom:trips": _TRIPS, "page_dom:review": _SHOTS,
    **{f"trips:{fn}": _TRIPS for fn in (
        "place", "against_camera_in", "find_runs", "judge", "boundaries", "group", "stretches",
        "in_focus", "sweep", "regions_to_read")},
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
            # When it was made is the time of the recording: one time, or no two agree.
            "rules": _rules(d.rules), "generated": GENERATED, "params": plain(d.params),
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
    if not isinstance(assets, (list, tuple)) or len(assets) > MAX_ITEMS:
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


def _iso(d) -> str | None:
    return None if d is None else d.isoformat()


def _day_of(text):
    return None if text is None else dt.date.fromisoformat(text)


def _aware(text):
    """A recorded UTC time as Python's photo source gives one: with its zone."""
    if text is None:
        return None
    return dt.datetime.fromisoformat(text).replace(tzinfo=dt.timezone.utc)


def _obs(o) -> dict:
    if o.place.region is not None and type(o.place.region) is not int:
        raise Unrecordable
    return {"shot": _graded(o.shot), "place": [o.place.region, o.place.state]}


def _obs_list(obs) -> list:
    if not isinstance(obs, (list, tuple)) or len(obs) > MAX_ITEMS:
        raise Unrecordable
    _one_kind(o.shot.taken_utc for o in obs)
    return [_obs(o) for o in obs]


def _run(r) -> dict:
    return {"region": r.region, "first": r.first.isoformat(), "last": r.last.isoformat(),
            "days": [d.isoformat() for d in r.days], "silent": [d.isoformat() for d in r.silent],
            "shots": [_obs(o) for o in r.shots], "reasons": list(r.reasons),
            "flags": list(r.flags), "status": r.status,
            "flight": [d.isoformat() for d in r.flight],
            "flight_photos": [list(n) for n in r.flight_photos],
            "jump": [d.isoformat() for d in r.jump], "jump_photos": list(r.jump_photos),
            "includable": [d.isoformat() for d in r.includable]}


def _any_run(r) -> dict:
    return {"region": r.region, "first": r.first.isoformat(), "last": r.last.isoformat(),
            "days": [d.isoformat() for d in r.days], "flight": [d.isoformat() for d in r.flight],
            "includable": [d.isoformat() for d in r.includable], "reasons": list(r.reasons),
            "status": r.status, "id": r.id, "start": _utc_text(r.start),
            "end": _utc_text(r.end)}


def _runs(runs) -> list:
    from wanderfill.plan.trips import Run

    if not isinstance(runs, (list, tuple)) or not all(isinstance(r, Run) for r in runs):
        raise Unrecordable
    if sum(len(r.shots) for r in runs) > MAX_ITEMS:
        raise Unrecordable
    _one_kind(o.shot.taken_utc for r in runs for o in r.shots)
    return [_run(r) for r in runs]


def _any_runs(runs) -> list:
    if not isinstance(runs, (list, tuple)):
        raise Unrecordable
    _one_kind(t for r in runs for t in (r.start, r.end))
    return [_any_run(r) for r in runs]


def _visit(v) -> dict:
    return {"id": v.id, "region": v.region, "date_from": _iso(v.date_from),
            "date_to": _iso(v.date_to), "quality": v.quality, "trip_id": v.trip_id}


def _visits(visits) -> list:
    return [[region, [_visit(v) for v in rows]] for region, rows in visits.items()]


def _home(h) -> list:
    return [h.region, _iso(h.first), _iso(h.last)]


def _track_rows(track) -> list:
    if not isinstance(track, (list, tuple, set, frozenset)):
        raise Unrecordable
    return [[d.isoformat(), r] for d, r in track]


def _gaps(gaps) -> list:
    if not isinstance(gaps, (list, tuple, range)):
        raise Unrecordable  # it would be used up by being looked at
    return list(gaps)


def _bound(b) -> dict:
    return {"before": b.before, "after": b.after, "suggestions": list(b.suggestions),
            "forced": b.forced}


def _rebuilt_shot(r: dict):
    from wanderfill.plan.review import Shot

    return Shot(dt.datetime.fromisoformat(r["taken"]), _aware(r["taken_utc"]), r["lat"],
                r["lon"], r["origin"], r["kind"], r["use"], r["late"], r["uuid"], r["zone"])


def _rebuilt_obs(rows: list):
    from wanderfill.plan.trips import Obs, Place

    return [Obs(_rebuilt_shot(r["shot"]), Place(*r["place"])) for r in rows]


def _rebuilt_run(r: dict):
    from wanderfill.plan.trips import Run

    days = lambda xs: tuple(dt.date.fromisoformat(d) for d in xs)  # noqa: E731
    return Run(r["region"], dt.date.fromisoformat(r["first"]), dt.date.fromisoformat(r["last"]),
               days(r["days"]), days(r["silent"]), tuple(_rebuilt_obs(r["shots"])),
               tuple(r["reasons"]), tuple(r["flags"]), r["status"], days(r["flight"]),
               tuple(tuple(n) for n in r["flight_photos"]), days(r["jump"]),
               tuple(r["jump_photos"]), days(r["includable"]))


@dataclasses.dataclass(frozen=True)
class _AnyRun:
    region: int
    first: dt.date
    last: dt.date
    days: tuple
    flight: tuple
    includable: tuple
    reasons: tuple
    status: str
    id: str
    start: dt.datetime
    end: dt.datetime


def _rebuilt_any(r: dict):
    days = lambda xs: tuple(dt.date.fromisoformat(d) for d in xs)  # noqa: E731
    return _AnyRun(r["region"], dt.date.fromisoformat(r["first"]),
                   dt.date.fromisoformat(r["last"]), days(r["days"]), days(r["flight"]),
                   days(r["includable"]), tuple(r["reasons"]), r["status"], r["id"],
                   _aware(r["start"]), _aware(r["end"]))


def _rebuilt_visits(rows: list):
    from wanderfill.api.client import Visit, YearOnly

    def when(text):
        if text is None:
            return None
        return YearOnly(int(text)) if len(text) == 4 else dt.date.fromisoformat(text)

    return {region: [Visit(v["id"], v["region"], when(v["date_from"]), when(v["date_to"]),
                           v["quality"], v["trip_id"]) for v in vs] for region, vs in rows}


def _rebuilt_homes(rows: list):
    from wanderfill.plan.trips import Home

    return [Home(r, _day_of(a), _day_of(b)) for r, a, b in rows]


def _rebuilt_bounds(rows: list):
    from wanderfill.plan.trips import Boundary

    return [Boundary(b["before"], b["after"], tuple(b["suggestions"]), b["forced"])
            for b in rows]


def _draft(d) -> dict:
    return {"rows": [{"run": r.run.id, "quality": r.quality, "words": r.words,
                      "first": r.first.isoformat(), "last": r.last.isoformat()} for r in d.rows],
            "date_from": d.date_from.isoformat(), "date_to": d.date_to.isoformat(),
            "members": list(d.members)}


def _trips(value: dict):
    from wanderfill.geo.resolve import Resolution
    from wanderfill.plan import trips as tr

    fn = value["fn"]
    track = [(dt.date.fromisoformat(d), r) for d, r in value.get("track", [])]
    unplaced = [dt.date.fromisoformat(d) for d in value.get("unplaced", [])]
    try:
        if fn == "place":
            answers = {(y, x): Resolution(y, x, a["region"], a["method"], a["distance_deg"],
                                          a["stale"]) for y, x, a in value["answers"]}
            p = tr.place(lambda y, x: answers[y, x], value["lat"], value["lon"])
            out = [p.region, p.state]
        elif fn == "against_camera_in":
            out = [_obs(o) for o in tr.against_camera_in(_rebuilt_obs(value["obs"]),
                                                         value["fast_kmh"])]
        elif fn == "find_runs":
            out = [_run(r) for r in tr.find_runs(
                _rebuilt_obs(value["obs"]), gap_days=value["gap_days"], track=track,
                flight_days=value["flight_days"], unplaced=unplaced)]
        elif fn == "judge":
            out = [_run(r) for r in tr.judge(
                [_rebuilt_run(r) for r in value["runs"]], _rebuilt_obs(value["obs"]),
                _rebuilt_visits(value["visits"]), since=_day_of(value["since"]),
                until=_day_of(value["until"]), track=track,
                assets=None if value["assets"] is None else
                {r["uuid"]: s.asset for r, s in zip(value["assets"], _rebuilt_shots(
                    [{**a, "region": 0, "near_boundary": False, "distance_deg": 0.0}
                     for a in value["assets"]]), strict=True)},
                home=_rebuilt_homes(value["home"]))]
        elif fn == "boundaries":
            out = [_bound(b) for b in tr.boundaries(
                [_rebuilt_run(r) for r in value["runs"]], gap_days=value["gap_days"],
                obs=_rebuilt_obs(value["obs"]), fast_kmh=value["fast_kmh"])]
        elif fn == "group":
            drafts, not_made = tr.group([_rebuilt_any(r) for r in value["runs"]],
                                        _rebuilt_bounds(value["boundaries"]), value["answers"])
            out = {"drafts": [_draft(d) for d in drafts],
                   "not_made": [{"runs": list(n.runs), "reasons": list(n.reasons)}
                                for n in not_made]}
        elif fn == "stretches":
            out = tr.stretches([_rebuilt_any(r) for r in value["runs"]],
                               _rebuilt_bounds(value["boundaries"]))
        elif fn == "in_focus":
            out = tr.in_focus([_rebuilt_any(r) for r in value["runs"]],
                              _rebuilt_bounds(value["boundaries"]), value["focus"])
        elif fn == "sweep":
            out = [[r.gap_days, r.runs, r.suggested, r.held] for r in tr.sweep(
                _rebuilt_obs(value["obs"]), _rebuilt_visits(value["visits"]),
                since=_day_of(value["since"]), until=_day_of(value["until"]), track=track,
                gaps=value["gaps"], fast_kmh=value["fast_kmh"],
                flight_days=value["flight_days"], unplaced=unplaced,
                home=_rebuilt_homes(value["home"]))]
        elif fn == "regions_to_read":
            out = sorted(tr.regions_to_read(
                _rebuilt_obs(value["obs"]), since=_day_of(value["since"]),
                until=_day_of(value["until"]), track=track, gaps=value["gaps"],
                flight_days=value["flight_days"], unplaced=unplaced))
        else:
            raise KeyError(fn)
        return value, {"value": plain(out)}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, error_of(exc)


def _whole(n) -> int:
    if type(n) is not int:
        raise Unrecordable
    return n


def _point(p) -> dict:
    if not (math.isfinite(p.lat) and math.isfinite(p.lon)) or type(p.name) is not str:
        raise Unrecordable
    return {"id": _whole(p.id), "series_id": _whole(p.series_id), "name": p.name,
            "lat": p.lat, "lon": p.lon}


def _objects(objects) -> list:
    """``(series, item) -> SeriesPoint`` in the dict's order."""
    return [[_whole(series), _whole(item), _point(p)] for (series, item), p in objects.items()]


def _catalogue(catalogue) -> list:
    return [[_whole(series), info.name if type(info.name) is str else _unrecordable(),
             [[_whole(i), n if type(n) is str else _unrecordable()] for i, n in info.items.items()]]
            for series, info in catalogue.items()]


def _ticked(ticked) -> list:
    """The lists as given, text ids and all: ``_ids`` reads them. A set in one order."""
    from conformance_reads import in_order

    def one(v):
        if type(v) not in (int, str, bool) and not (type(v) is float and math.isfinite(v)):
            raise Unrecordable
        return v

    out = []
    for series, items in ticked.items():
        if not isinstance(items, (list, tuple, set, frozenset)):
            raise Unrecordable
        out.append([one(series), in_order(one(i) for i in items)])
    return out


def _graded_list(shots) -> list:
    if not isinstance(shots, (list, tuple)):
        raise Unrecordable
    _one_kind(s.taken_utc for s in shots)
    return [_graded(s) for s in shots]


def _rebuilt_objects(rows: list) -> dict:
    from wanderfill.geo.tiles import SeriesPoint

    return {(series, item): SeriesPoint(p["id"], p["series_id"], p["name"], p["lat"], p["lon"])
            for series, item, p in rows}


def _rebuilt_catalogue(rows: list) -> dict:
    from wanderfill.plan.review import SeriesInfo

    return {series: SeriesInfo(name, {i: n for i, n in items}) for series, name, items in rows}


def _candidate(c) -> dict:
    return {"series": c.series, "item": c.item, "series_name": c.series_name, "name": c.name,
            "lat": c.lat, "lon": c.lon, "km": c.km, "at": c.at.isoformat(), "photos": c.photos,
            "days": c.days, "origins": list(c.origins), "fast_near": c.fast_near,
            "conflict": c.conflict, "thin": c.thin, "one_spot": c.one_spot}


class _Tiles:
    """A reader that answers what was recorded, and says which tiles were asked for."""

    def __init__(self, tiles: list):
        self.answers = {(x, y): (points, failed) for x, y, points, failed in tiles}
        self.failed: set = set()
        self.asked: list = []

    def series_points(self, z, x, y):
        from wanderfill.geo.tiles import SeriesPoint

        self.asked.append([x, y])
        if (x, y) not in self.answers:
            raise Unrecordable  # it asks for what the recording never saw
        points, failed = self.answers[x, y]
        if failed:
            self.failed.add(("series2", z, x, y))
        else:
            self.failed.discard(("series2", z, x, y))
        return [SeriesPoint(p["id"], p["series_id"], p["name"], p["lat"], p["lon"])
                for p in points]


def _series_candidates(value: dict):
    from wanderfill.plan import review as rv

    fn = value["fn"]
    try:
        if fn == "harvest":
            reader = _Tiles(value["tiles"])
            objects, unread = rv.harvest(_rebuilt_graded(value["shots"]), reader,
                                         radius_km=value["radius_km"], zoom=value["zoom"])
            out = {"objects": _objects(objects), "unread": unread, "asked": reader.asked}
        else:
            shots = _rebuilt_graded(value["shots"])
            objects = _rebuilt_objects(value["objects"])
            ticked = {series: set(items) for series, items in value["ticked"]}
            if fn == "find_candidates":
                out = [_candidate(c) for c in rv.find_candidates(
                    shots, objects, _rebuilt_catalogue(value["catalogue"]), ticked,
                    radius_km=value["radius_km"], skip=frozenset(value["skip"]))]
            elif fn == "count_skipped":
                out = rv.count_skipped(shots, objects, ticked, radius_km=value["radius_km"],
                                       skip=frozenset(value["skip"]))
            elif fn == "recall":
                out = rv.recall(shots, objects, ticked, value["radii"],
                                catalogue=_rebuilt_catalogue(value["catalogue"]))
            else:
                raise KeyError(fn)
        return value, {"value": plain(out)}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, error_of(exc)

SERIES_LIST = ROOT + "/review.json"
SERIES_ANSWERS = ROOT + "/series-answers.json"
WHEN = "2026-01-01T00:00:00+00:00"


def _list_text(m) -> str:
    """``Stored.to_json`` without going through it, which records a ``list_file``."""
    return json.dumps(m._stored(), indent=1, ensure_ascii=False, allow_nan=False)


def _jsonable(v):
    """A ``Manifest`` argument as JSON holds it; whether that changes anything is checked
    where it is recorded."""
    if isinstance(v, dt.date):
        return v.isoformat()
    if isinstance(v, dict):
        return {k: _jsonable(x) for k, x in v.items()}
    if isinstance(v, (list, tuple)):
        return [_jsonable(x) for x in v]
    if isinstance(v, (set, frozenset)):
        from conformance_reads import in_order
        return in_order(_jsonable(x) for x in v)
    return v


def _made(args: dict):
    """``Manifest(**args)`` with each candidate given as its row."""
    from wanderfill.plan import review as rv

    rows = args["candidates"]
    candidates = ([rv.Candidate(**r) if isinstance(r, dict) and set(r) == {
        f.name for f in dataclasses.fields(rv.Candidate)} else r for r in rows]
        if isinstance(rows, list) else rows)
    return rv.Manifest(**{**args, "candidates": candidates})


def _outcome(make) -> dict:
    try:
        return {"value": _list_text(make())}
    except Unrecordable:
        raise
    except Exception as exc:
        return error_of(exc)


def _loaded(packed: dict, tmp: Path):
    """The list in a file, loaded; one Python cannot load was never shown to anybody."""
    from conformance import unpack

    from wanderfill.plan import review as rv

    path = tmp / "review.json"
    path.write_bytes(unpack(packed))
    try:
        return rv.Manifest.load(path)
    except Exception:
        raise Unrecordable from None
    finally:
        path.unlink()


class _Live:
    """A client that answers what the recorded one did, and nothing it was not asked."""

    def __init__(self, value: dict):
        self.value = value

    def account_id(self):
        if self.value["account"] is None:
            raise Unrecordable
        return self.value["account"]

    def snapshot(self, regions=None, **kw):
        if self.value["snapshot"] is None:
            raise Unrecordable
        return json.loads(json.dumps(self.value["snapshot"]))


def _read_series_from(value: dict):
    from wanderfill.plan.review import SeriesInfo

    def read_series(client, series_id):
        got = value["series"]
        if got is None:
            raise Unrecordable
        return (SeriesInfo(got["name"], {i: n for i, n in got["items"]}), set(got["ticked"]))
    return read_series


def _series_list(value: dict, tmp: Path):
    from unittest import mock

    from conformance import unpack

    from wanderfill.plan import review as rv

    fn = value["fn"]
    if fn == "make":
        return value, _outcome(lambda: _made(value["args"]))
    if fn == "load":
        path = tmp / "review.json"
        path.write_bytes(unpack(value))
        try:
            out = _outcome(lambda: rv.Manifest.load(path))
        finally:
            path.unlink()
        if "message" in out:
            out["message"] = out["message"].replace(str(path), SERIES_LIST)
        return value, out
    m = _loaded(value["manifest"], tmp) if "manifest" in value else None
    try:
        if fn == "page":
            page = rv.render_page(m).encode("utf-8")
            out = {"sha256": hashlib.sha256(page).hexdigest(), "size": len(page)}
        elif fn == "answers":
            path = tmp / "series-answers.json"
            path.write_bytes(unpack(value))
            try:
                answers, sha256, said = rv.read_answers_said(path, m)
            except Exception as exc:
                out = error_of(exc)
                out["message"] = out["message"].replace(str(path), SERIES_ANSWERS)
                return value, out
            finally:
                path.unlink()
            out = {"answers": [[s, i, a] for (s, i), a in answers.items()], "sha256": sha256,
                   "said": [[s, i, texts] for (s, i), texts in said.items()]}
        elif fn in ("plan_series", "plan_named"):
            with mock.patch.object(rv, "read_series", _read_series_from(value)):
                if fn == "plan_series":
                    plan = rv.plan_for_series(
                        m, {(s, i): a for s, i, a in value["answers"]}, value["series_id"],
                        _Live(value), answers_sha256=value["answers_sha256"],
                        said=None if value["said"] is None
                        else {(s, i): texts for s, i, texts in value["said"]})
                else:
                    plan = rv.plan_for_named(value["series_id"], value["name"], value["said"],
                                             _Live(value))
            plan.created = WHEN
            out = {"value": plan.to_json()}
        else:
            raise KeyError(fn)
        return value, {"value": plain(out["value"] if "value" in out else out)}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, error_of(exc)



_CREATED = re.compile(rb'^ "created": "[^"\\]*",$', re.M)


def _fixed_created(data: bytes) -> bytes:
    """A list as it was written, with the time it was written fixed: it is not hashed, and
    it is the time of the recording, which no two recordings agree on."""
    return _CREATED.sub(b' "created": "' + CREATED.encode() + b'",', data, count=1)


def _list_file(value: dict, tmp: Path, name: str = "list.json") -> Path:
    from conformance import unpack

    path = tmp / name
    path.write_bytes(unpack(value))
    return path


def _list_error(exc: BaseException, tmp: Path) -> dict:
    out = error_of(exc)
    out["message"] = out["message"].replace(str(tmp), ROOT)
    return out


def _trip_list(value: dict, tmp: Path):
    from wanderfill.api.client import Visit
    from wanderfill.plan import trip_list as tl
    from wanderfill.plan.trips import SweepRow

    fn = value["fn"]
    made: list[Path] = []
    try:
        if fn == "load":
            path = _list_file(value["list"], tmp)
            made.append(path)
            out = tl.TripList.load(path)._stored()
        elif fn == "build_list":
            v = value
            visits = {region: [Visit(**r["visit"]) if "visit" in r else r["row"] for r in rows]
                      for region, rows in v["visits"]}
            for rows in visits.values():
                for i, r in enumerate(rows):
                    if isinstance(r, Visit):
                        rows[i] = dataclasses.replace(r, date_from=_rebuilt_when(r.date_from),
                                                      date_to=_rebuilt_when(r.date_to))
            assets = {a["uuid"]: s.asset for a, s in zip(v["assets"], _rebuilt_shots(
                [{**a, "region": 0, "near_boundary": False, "distance_deg": 0.0}
                 for a in v["assets"]]), strict=True)}
            out = tl.build_list(
                [_rebuilt_run(r) for r in v["runs"]], _rebuilt_bounds(v["boundaries"]),
                account=v["account"], created=v["created"], names=dict(v["names"]),
                visits=visits, trips=v["trips"], params=v["params"], sources=v["sources"],
                no_track=v["no_track"], coverage=v["coverage"], left_out=v["left_out"],
                sweep=[SweepRow(*r) for r in v["sweep"]], assets=assets)._stored()
        elif fn == "render_page":
            path = _list_file(value["list"], tmp)
            made.append(path)
            page = tl.render_page(tl.TripList.load(path))
            # The template is the same every time: what is between its two halves is kept,
            # and that the rest is the template is checked here.
            from importlib.resources import files
            template = files("wanderfill.plan").joinpath("trips_page.html").read_text(
                encoding="utf-8")
            before, after = template.split("__DATA__")
            if not (page.startswith(before) and page.endswith(after)):
                raise Unrecordable
            out = {"data": page[len(before):len(page) - len(after)]}
        elif fn == "read_answers":
            path = _list_file(value["list"], tmp)
            answers = _list_file(value["answers"], tmp, "answers.json")
            made += [path, answers]
            got, sha = tl.read_answers(answers, tl.TripList.load(path))
            out = {"answers": got, "sha256": sha}
        elif fn == "words_problem":
            out = tl.words_problem(value["text"])
        elif fn == "said_problem":
            out = tl.said_problem(value["text"])
        elif fn == "left_out":
            out = tl.left_out(_rebuilt_obs(value["obs"]), since=_day_of(value["since"]),
                              until=_day_of(value["until"]), other_origin=value["other_origin"],
                              no_place=value["no_place"])
        else:
            raise KeyError(fn)
        return value, {"value": plain(out)}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, _list_error(exc, tmp)
    finally:
        for p in made:
            p.unlink(missing_ok=True)


def _rebuilt_when(text):
    from wanderfill.api.client import YearOnly

    if text is None:
        return None
    return YearOnly(int(text)) if len(text) == 4 else dt.date.fromisoformat(text)


def _stored_bytes(listed) -> dict:
    """A list or a manifest as ``to_json`` writes it, without calling it (phase 1 records
    every list ``to_json`` makes), its ``created`` fixed. Unrecordable where it cannot be
    written, also by a test that makes hashing fail with pytest's own exception."""
    from conformance import pack

    try:
        data = json.dumps(listed._stored(), indent=1, ensure_ascii=False,
                          allow_nan=False).encode("utf-8")
    except (KeyboardInterrupt, SystemExit):
        raise
    except BaseException:
        raise Unrecordable from None
    return pack(_fixed_created(data))


def _ask(value: dict, tmp: Path):
    from conformance import unpack

    from wanderfill.plan import review as rv
    from wanderfill.plan import series_ask as sa
    from wanderfill.plan import trip_ask as ta
    from wanderfill.plan import trip_list as tl

    fn = value["fn"]
    made: list[Path] = []
    answers_path = tmp / "answers.json"
    try:
        if fn in ("trip_questions", "trip_record"):
            path = _list_file(value["list"], tmp)
            made.append(path)
            listed = tl.TripList.load(path)
        elif fn in ("series_questions", "series_record"):
            path = _list_file(value["list"], tmp)
            made.append(path)
            listed = rv.Manifest.load(path)
        if fn == "trip_questions":
            out = ta.questions(listed, value["answers"])
        elif fn == "series_questions":
            answers = {(s, i): a for s, i, a in value["answers"]} if value["answers"] is not None \
                else None
            out = sa.questions(listed, answers, value["series"])
        elif fn in ("trip_record", "series_record"):
            made += [answers_path, tmp / ".answers.json.lock"]
            if value["before"] is not None:
                answers_path.write_bytes(unpack(value["before"]))
            if fn == "trip_record":
                got = ta.record(answers_path, listed, value["said"], dict(value["runs"]),
                                dict(value["cuts"]), replace=value["replace"])
            else:
                got = sa.record(answers_path, listed, value["said"], dict(value["items"]),
                                replace=value["replace"])
                got = sorted([s, i, a] for (s, i), a in got.items())
            out = {"answers": got, "file": answers_path.read_text(encoding="utf-8")}
        elif fn == "pairs":
            out = list(ta.pairs(value["specs"], value["what"]).items())
        elif fn == "days_of":
            out = list(ta.days_of(value["specs"]).items())
        else:
            raise KeyError(fn)
        return value, {"value": plain(out)}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, _list_error(exc, tmp)
    finally:
        for p in made:
            p.unlink(missing_ok=True)
def _page_dom(value: dict, tmp: Path):
    """Node's run of the body on the page Python renders from the recorded list, which has to
    be what the test saw."""
    import page_dom
    from conformance import unpack

    from wanderfill.plan import review as rv
    from wanderfill.plan import trip_list as tl

    kind = value["fn"]
    path = tmp / "list.json"
    path.write_bytes(unpack(value["list"]))
    try:
        if kind == "trips":
            m = tl.TripList.load(path)
            page = tl.render_page(m)
        else:
            m = rv.Manifest.load(path)
            page = rv.render_page(m)
    except Exception:
        raise Unrecordable from None
    finally:
        path.unlink()
    hooks, page_dom.HOOKS[:] = page_dom.HOOKS[:], []
    try:
        done = page_dom.run_page(kind, tmp, m, page, value["body"])
    finally:
        page_dom.HOOKS[:] = hooks
        for name in ("page.html", "body.js"):
            (tmp / name).unlink(missing_ok=True)
    out = {"stdout": done.stdout, "status": done.returncode}
    if out != value["seen"]:
        raise Unrecordable
    return {k: value[k] for k in ("fn", "list", "body")}, out


def install_page_dom(rec, keep, trips_list, series_list) -> None:
    """``page_dom``: each run of a page harness by a test, with the list and the body."""
    import page_dom

    per_test: dict[tuple[str, str | None], int] = {}

    def heard(kind, m, body, done) -> None:
        if not rec.recording or page_dom.NODE is None:
            return
        try:
            value = plain({"fn": kind,
                           "list": trips_list(m) if kind == "trips" else series_list(m),
                           "body": body,
                           # The list's time is the recording's, and so is the page's.
                           "seen": {"stdout": rec.scrub_text(done.stdout),
                                    "status": done.returncode}})
        except Exception:  # recording never changes what a test sees
            return
        if len(json.dumps(value)) > MAX_LIST_INPUT:
            return
        mine = (kind, rec.test)
        if per_test.get(mine, 0) >= PER_TEST_DOM:
            return
        per_test[mine] = per_test.get(mine, 0) + 1
        keep("page_dom", f"page_dom:{kind}", value)

    page_dom.HOOKS.append(heard)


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
    if name == "series_candidates":
        return _series_candidates(value)
    if name == "trips":
        return _trips(value)
    if name == "trip_list":
        return _trip_list(value, tmp)
    if name == "ask":
        return _ask(value, tmp)
    if name == "series_list":
        return _series_list(value, tmp)
    if name == "page_dom":
        return _page_dom(value, tmp)
    if name == "photos_library":
        return _photos_library(value, tmp)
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
    per_test: dict[tuple[str, str | None], int] = {}

    def keep(kind: str, fn: str, value) -> None:
        """Record one input of ``fn`` while fewer than ``PER_FN`` are held. For a function
        in ``ABOUT`` a test that is about it is past that limit, and the input is named for
        that test and for no other."""
        about = any((rec.test or "").startswith(t) for t in ABOUT.get(fn, ()))
        text = json.dumps(value)
        if kind in BOUNDED and len(text) > MAX_INPUT:
            return
        digest = hashlib.sha256(text.encode()).hexdigest()
        if digest not in rec.inputs.get(kind, {}):
            if counts.get(fn, 0) >= (PER_FN_BOUNDED if kind in BOUNDED else PER_FN) and not about:
                return
            if kind in BOUNDED and about:
                mine = (fn, rec.test)
                if per_test.get(mine, 0) >= PER_TEST:
                    return
                per_test[mine] = per_test.get(mine, 0) + 1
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
    def candidates_in(fn: str, value) -> None:
        try:
            value = plain({"fn": fn, **value()})
        except Unrecordable:
            return
        keep("series_candidates", f"series_candidates:{fn}", value)

    wrap(rv.find_candidates, lambda shots, objects, catalogue, ticked, *,
         radius_km=rv.RADIUS_KM, skip=rv.SKIP_SERIES: candidates_in("find_candidates", lambda: {
             "shots": _graded_list(shots), "objects": _objects(objects),
             "catalogue": _catalogue(catalogue), "ticked": _ticked(ticked),
             "radius_km": radius_km, "skip": sorted(skip)}))
    wrap(rv.count_skipped, lambda shots, objects, ticked, *, radius_km=rv.RADIUS_KM,
         skip=rv.SKIP_SERIES: candidates_in("count_skipped", lambda: {
             "shots": _graded_list(shots), "objects": _objects(objects),
             "ticked": _ticked(ticked), "radius_km": radius_km, "skip": sorted(skip)}))
    wrap(rv.recall, lambda shots, objects, ticked, radii=(0.2, 0.5, 1.0, 2.0), *, catalogue:
         candidates_in("recall", lambda: {
             "shots": _graded_list(shots), "objects": _objects(objects),
             "ticked": _ticked(ticked),
             "radii": list(radii) if isinstance(radii, (list, tuple)) else _unrecordable(),
             "catalogue": _catalogue(catalogue)}))

    # `harvest` is recorded with what its reader answered: each tile it asked for, the
    # objects that tile gave and whether it was then in `failed`. Replayed, a reader answers
    # from those, and the objects, the count and the tiles asked for are compared.
    from conformance import _replace_everywhere

    harvest = rv.harvest

    class Answers:
        def __init__(self, reader):
            self.reader, self.tiles, self.asked = reader, [], False
            self.failed = self

        def series_points(self, z, x, y):
            self.asked = True  # a reader that then raises has given nothing to replay
            points = list(self.reader.series_points(z, x, y))
            self.tiles.append([x, y, points])
            return points

        def __contains__(self, key):
            failed = key in self.reader.failed
            if self.tiles and len(self.tiles[-1]) == 3 and key[2:] == tuple(self.tiles[-1][:2]):
                self.tiles[-1].append(failed)
            return failed

    def harvested(shots, reader, **kw):
        shots = shots if isinstance(shots, (list, tuple)) else list(shots)
        answers = Answers(reader)

        def record():
            candidates_in("harvest", lambda: {
                "shots": _graded_list(shots), "radius_km": kw["radius_km"],
                "zoom": kw.get("zoom", 9),
                "tiles": [[x, y, [_point(p) for p in points], *rest]
                          for x, y, points, *rest in answers.tiles]
                if all(len(t) == 4 for t in answers.tiles) else _unrecordable()})

        done = False
        try:
            out = harvest(shots, answers, **kw)
            done = True
            return out
        finally:
            if done or not answers.asked:
                try:
                    record()
                except Exception:  # recording never changes what a test sees
                    pass

    harvested.__wrapped__ = harvest
    _replace_everywhere(harvest, harvested)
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
    from conformance import _replace_everywhere

    from wanderfill.plan import trips as tr

    def trips_in(fn: str, value: dict) -> None:
        try:
            value = plain({"fn": fn, **value})
        except Unrecordable:
            return
        keep("trips", f"trips:{fn}", value)

    def days(xs) -> list:
        if not isinstance(xs, (list, tuple, set, frozenset)):
            raise Unrecordable
        return sorted(d.isoformat() for d in xs)

    def assets_of(assets):
        if assets is None:
            return None
        return [_asset(a) for a in assets.values()]

    place = tr.place

    def placed(resolve, lat, lon):
        """`place`, with what its resolver answered kept for the replay."""
        seen = []

        def asking(y, x):
            r = resolve(y, x)
            seen.append([y, x, {"region": r.region, "method": r.method,
                                "distance_deg": r.distance_deg, "stale": r.stale}])
            return r
        out = place(asking, lat, lon)
        if rec.recording and finite(lat, lon) and all(finite(y, x) for y, x, _ in seen):
            trips_in("place", {"lat": lat, "lon": lon, "answers": seen})
        return out
    placed.__wrapped__ = place
    _replace_everywhere(place, placed)

    wrap(tr.against_camera_in, lambda obs, fast_kmh: trips_in("against_camera_in", {
        "obs": _obs_list(obs), "fast_kmh": fast_kmh}))
    wrap(tr.find_runs, lambda obs, *, gap_days=tr.GAP_DAYS, track=(), flight_days=True,
         unplaced=(): trips_in("find_runs", {
             "obs": _obs_list(obs), "gap_days": gap_days, "track": _track_rows(track),
             "flight_days": flight_days, "unplaced": days(unplaced)}))
    wrap(tr.judge, lambda runs, obs, visits, *, since, until, track=(), assets=None, home=():
         trips_in("judge", {
             "runs": _runs(runs), "obs": _obs_list(obs), "visits": _visits(visits),
             "since": _iso(since), "until": _iso(until), "track": _track_rows(track),
             "assets": assets_of(assets), "home": [_home(h) for h in home]}))
    wrap(tr.boundaries, lambda runs, *, gap_days, obs, fast_kmh=None: trips_in("boundaries", {
        "runs": _runs(runs), "gap_days": gap_days, "obs": _obs_list(obs),
        "fast_kmh": fast_kmh}))
    wrap(tr.group, lambda runs, boundaries, answers: trips_in("group", {
        "runs": _any_runs(runs), "boundaries": [_bound(b) for b in boundaries],
        "answers": answers}))
    wrap(tr.stretches, lambda runs, boundaries: trips_in("stretches", {
        "runs": _any_runs(runs), "boundaries": [_bound(b) for b in boundaries]}))
    wrap(tr.in_focus, lambda runs, boundaries, focus: trips_in("in_focus", {
        "runs": _any_runs(runs), "boundaries": [_bound(b) for b in boundaries],
        "focus": sorted(focus)}))
    wrap(tr.sweep, lambda obs, visits, *, since, until, track=(), gaps=tr.SWEEP_GAPS,
         fast_kmh=None, flight_days=True, unplaced=(), home=(): trips_in("sweep", {
             "obs": _obs_list(obs), "visits": _visits(visits), "since": _iso(since),
             "until": _iso(until), "track": _track_rows(track), "gaps": _gaps(gaps),
             "fast_kmh": fast_kmh, "flight_days": flight_days, "unplaced": days(unplaced),
             "home": [_home(h) for h in home]}))
    wrap(tr.regions_to_read, lambda obs, *, since, until, track=(), gaps=tr.SWEEP_GAPS,
         flight_days=True, unplaced=(): trips_in("regions_to_read", {
             "obs": _obs_list(obs), "since": _iso(since), "until": _iso(until),
             "track": _track_rows(track), "gaps": _gaps(gaps), "flight_days": flight_days,
             "unplaced": days(unplaced)}))
    from wanderfill.api.client import Visit
    from wanderfill.plan import trip_list as tl

    def list_in(fn: str, value: dict) -> None:
        try:
            value = plain({"fn": fn, **value})
        except Unrecordable:
            return
        keep("trip_list", f"trip_list:{fn}", value)

    def list_bytes(trip_list) -> dict:
        # A test may make hashing fail on purpose, with pytest's own exception: the
        # recording must not be where it fails.
        try:
            # What `to_json` writes, without it: phase 1 records every list `to_json` makes.
            data = json.dumps(trip_list._stored(), indent=1, ensure_ascii=False,
                              allow_nan=False).encode("utf-8")
        except (KeyboardInterrupt, SystemExit):
            raise
        except BaseException:
            raise Unrecordable from None
        return pack(_fixed_created(data))

    load = tl.TripList.load.__func__

    def loading(cls, path):
        try:
            if rec.recording:
                list_in("load", {"list": pack(_fixed_created(Path(path).read_bytes()))})
        except OSError:
            pass
        return load(cls, path)
    tl.TripList.load = classmethod(loading)

    def visit_rows(visits) -> list:
        out = []
        for region, rows in visits.items():
            if not isinstance(rows, (list, tuple)):
                raise Unrecordable
            out.append([region, [{"visit": _visit(r)} if isinstance(r, Visit) else {"row": r}
                                 for r in rows]])
        return out

    def built(runs, boundaries, *, account, created, names, visits, trips, params, sources,
              no_track, coverage, left_out, sweep, assets):
        if not isinstance(trips, (list, tuple)):
            raise Unrecordable
        list_in("build_list", {
            "runs": _runs(runs), "boundaries": [_bound(b) for b in boundaries],
            "account": account, "created": CREATED, "names": list(names.items()),
            "visits": visit_rows(visits), "trips": list(trips), "params": params,
            "sources": list(sources), "no_track": no_track, "coverage": coverage,
            "left_out": left_out, "sweep": [[r.gap_days, r.runs, r.suggested, r.held]
                                            for r in sweep],
            "assets": [_asset(a) for a in assets.values()]})
    wrap(tl.build_list, built)
    wrap(tl.render_page, lambda trip_list: list_in("render_page", {"list": list_bytes(trip_list)}))

    def answers_read(path, trip_list):
        list_in("read_answers", {"list": list_bytes(trip_list),
                                 "answers": pack(Path(path).read_bytes())})
    wrap(tl.read_answers, answers_read)
    wrap(tl.words_problem, lambda words: text(words) and list_in("words_problem",
                                                                  {"text": words}))
    wrap(tl.said_problem, lambda said: (not isinstance(said, str) or text(said))
         and list_in("said_problem", {"text": said}))
    wrap(tl.left_out, lambda obs, *, since, until, other_origin=0, no_place=0: list_in(
        "left_out", {"obs": _obs_list(obs), "since": _iso(since), "until": _iso(until),
                     "other_origin": other_origin, "no_place": no_place}))
    from wanderfill.plan import series_ask as sa
    from wanderfill.plan import trip_ask as ta

    def ask_in(fn: str, value: dict) -> None:
        try:
            value = plain({"fn": fn, **value})
        except Unrecordable:
            return
        keep("ask", f"ask:{fn}", value)

    def before_of(path):
        p = Path(path)
        return pack(p.read_bytes()) if p.exists() else None

    def pairs_of(mapping) -> list:
        if not isinstance(mapping, Mapping):
            raise Unrecordable
        return [[k, v] for k, v in mapping.items()]

    wrap(ta.questions, lambda trip_list, answers=None: ask_in("trip_questions", {
        "list": _stored_bytes(trip_list), "answers": answers}))
    wrap(sa.questions, lambda manifest, answers=None, series=None: ask_in("series_questions", {
        "list": _stored_bytes(manifest),
        "answers": None if answers is None else sorted([s, i, a] for (s, i), a in answers.items()),
        "series": series}))
    wrap(ta.record, lambda path, trip_list, said, runs={}, cuts={}, *, replace=False: ask_in(
        "trip_record", {"list": _stored_bytes(trip_list), "before": before_of(path),
                        "said": said, "runs": pairs_of(runs), "cuts": pairs_of(cuts),
                        "replace": replace}))
    wrap(sa.record, lambda path, manifest, said, items, *, replace=False: ask_in(
        "series_record", {"list": _stored_bytes(manifest), "before": before_of(path),
                          "said": said, "items": pairs_of(items), "replace": replace}))
    wrap(ta.pairs, lambda specs, what: ask_in("pairs", {"specs": list(specs), "what": what}))
    wrap(ta.days_of, lambda specs: ask_in("days_of", {"specs": list(specs)}))
    # A file that cannot be read raises here, which `wrap` swallows: it is not recorded.
    wrap(files.load, lambda path: track("load", path))
    wrap(files.load_every, lambda path: track("load_every", path))
    listed = install_series_list(rec, wrap, keep)
    install_page_dom(rec, keep, list_bytes, listed)
    install_photos_library(rec)


# -- photos_library: the reader of the Mac's Photos database ---------------------------------

PHOTOS_READINGS = ("assets", "points", "without_location")
# Tests whose library holds the time they ran, which no two recordings share.
PHOTOS_UNSTABLE = ("tests/test_quirks.py::test_unset_bounds_are_open",)
# What a test library may hold before it is not kept: the tests build a few dozen photos.
MAX_DATABASE_ROWS = 2_000


def _sql_value(v):
    """A value of the database as JSON holds it: a REAL stays a float and an INTEGER an int,
    and a BLOB is ``{"blob": base64}``."""
    import base64

    if v is None or isinstance(v, (int, str)):
        return v
    if isinstance(v, float):
        return v
    if isinstance(v, bytes):
        return {"blob": base64.b64encode(v).decode()}
    raise Unrecordable


def _database(db: Path) -> dict:
    """What a database holds, so it can be made again anywhere: the ``sql`` of every table
    and index in the order they were made, and each table's rows with their rowids, every
    value with its storage class. Not its bytes, which carry the version of the SQLite that
    wrote them and would make a fixture differ between the machine that records and CI."""
    import sqlite3

    con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    try:
        schema, tables = [], {}
        for kind, name, sql in con.execute(
                "SELECT type, name, sql FROM sqlite_master ORDER BY rowid"):
            if sql is None or name.startswith("sqlite_"):
                continue
            schema.append(sql)
            if kind != "table":
                continue
            cur = con.execute(f'SELECT rowid, * FROM "{name}" ORDER BY rowid')
            columns = [d[0] for d in cur.description][1:]
            rows = [[_sql_value(v) for v in row] for row in cur.fetchall()]
            if len(rows) > MAX_DATABASE_ROWS:
                raise Unrecordable
            tables[name] = {"columns": columns, "rows": rows}
        return {"schema": schema, "tables": tables}
    except sqlite3.Error:
        # Not a database, or a damaged one: kept as the bytes it is, where they are few.
        data = db.read_bytes()
        if len(data) > 65_536:
            raise Unrecordable from None
        from conformance import pack
        return {"raw": pack(data)}
    finally:
        con.close()


def _make_database(spec: dict, db: Path) -> None:
    """The database ``_database`` described, at ``db``."""
    import base64
    import sqlite3

    from conformance import unpack

    def value(v):
        return base64.b64decode(v["blob"]) if isinstance(v, dict) else v

    db.parent.mkdir(parents=True)
    if "raw" in spec:
        db.write_bytes(unpack(spec["raw"]))
        return
    con = sqlite3.connect(db)
    try:
        for sql in spec["schema"]:
            con.execute(sql)
        for name, table in spec["tables"].items():
            cols = ", ".join(["rowid", *(f'"{c}"' for c in table["columns"])])
            marks = ", ".join("?" * (len(table["columns"]) + 1))
            con.executemany(f'INSERT INTO "{name}" ({cols}) VALUES ({marks})',
                            [[value(v) for v in row] for row in table["rows"]])
        con.commit()
    finally:
        con.close()


def _photos_call(src, fn: str) -> dict:
    """One reading as it was asked for: the database as it stood when it was asked, or null
    where there was none, and the source's settings."""
    import tempfile

    from wanderfill.sources import photos_app as pa

    origins = src.origins
    if origins is not None:
        if not isinstance(origins, (set, frozenset)) or not pa.ORIGINS.issuperset(origins):
            raise Unrecordable  # a typo: Swift's origins cannot be one
        origins = sorted(origins)
    if type(src.since) not in (type(None), dt.date) or type(src.until) not in (
            type(None), dt.date):
        raise Unrecordable
    value = {"fn": fn, "since": None if src.since is None else src.since.isoformat(),
             "until": None if src.until is None else src.until.isoformat(),
             "precision": src.precision if type(src.precision) is int else _unrecordable(),
             "origins": origins, "database": None}
    if (Path(src.library) / "database" / "Photos.sqlite").exists():
        with tempfile.TemporaryDirectory(prefix="wf-conformance-photos-") as tmp:
            value["database"] = _database(src._copy_database(Path(tmp)))
    return plain(value)


def _photos_error(exc: BaseException, tmp: Path) -> dict:
    """A refusal of the reader: its own (no database, no origin named) or SQLite's, both in
    their words; anything else is Python falling over a value, and Swift fails there too."""
    import sqlite3

    out = {"error": type(exc).__name__, "message": str(exc).replace(str(tmp), ROOT)}
    if not isinstance(exc, (ValueError, FileNotFoundError, sqlite3.DatabaseError)):
        out["accidental"] = True
    return out


def _photos_library(value: dict, tmp: Path):
    import shutil

    from wanderfill.sources.photos_app import PhotosAppSource

    library = tmp / "library"
    shutil.rmtree(library, ignore_errors=True)
    if value["database"] is not None:
        _make_database(value["database"], library / "database" / "Photos.sqlite")
    day = dt.date.fromisoformat
    try:
        src = PhotosAppSource(
            library=library, since=value["since"] and day(value["since"]),
            until=value["until"] and day(value["until"]), precision=value["precision"],
            origins=None if value["origins"] is None else frozenset(value["origins"]))
        fn = value["fn"]
        if fn == "assets":
            out = [{"uuid": a.uuid, "taken": a.taken.isoformat(),
                    "taken_utc": _utc_text(a.taken_utc), "zone": a.zone, "lat": a.lat,
                    "lon": a.lon, "directory": a.directory, "filename": a.filename,
                    "original_name": a.original_name, "place": a.place, "selfie": a.selfie,
                    "favorite": a.favorite, "video": a.video, "importer": a.importer,
                    "captured": a.captured, "camera": a.camera, "origin": a.origin}
                   for a in src.assets()]
        elif fn == "points":
            out = [[p.date.isoformat(), p.lat, p.lon, p.weight] for p in src.points()]
        elif fn == "without_location":
            out = [[p.uuid, p.date.isoformat(), p.origin, p.by_capture]
                   for p in src.without_location()]
        else:
            raise KeyError(fn)
        return value, {"value": plain(out), "importer_column": src.importer_column,
                       "capture_column": src.capture_column,
                       "records_origin": src.records_origin}
    except Unrecordable:
        raise
    except Exception as exc:
        return value, _photos_error(exc, tmp)
    finally:
        shutil.rmtree(library, ignore_errors=True)


def install_photos_library(rec) -> None:
    """``photos_library``: each reading of ``PhotosAppSource`` a test makes, with the
    database it read. The methods are wrapped on the class, since the readers are made
    anywhere."""
    from wanderfill.sources import photos_app as pa

    def wrapped(fn: str, original):
        def reading(self):
            if rec.recording and rec.test not in PHOTOS_UNSTABLE:
                try:
                    rec.add("photos_library", _photos_call(self, fn))
                except Exception:  # recording never changes what a test sees
                    pass
            return original(self)
        reading.__wrapped__ = original
        return reading

    for fn in PHOTOS_READINGS:
        setattr(pa.PhotosAppSource, fn, wrapped(fn, getattr(pa.PhotosAppSource, fn)))


def install_series_list(rec, wrap, keep):
    """``series_list``: what a list is made of, loaded from, shown as and answered with, and
    the plans made from it with what the client answered. Returns how a list is kept."""
    import copy

    from conformance import _replace_everywhere, pack

    from wanderfill.plan import review as rv

    def list_in(fn: str, value) -> None:
        try:
            value = plain({"fn": fn, **value()})
        except Unrecordable:
            return
        if len(json.dumps(value)) > MAX_LIST_INPUT:  # a list made big to time it
            return
        keep("series_list", f"series_list:{fn}", value)

    def listed(m) -> dict:
        """The list as its file, its time the recording's."""
        twin = copy.copy(m)
        object.__setattr__(twin, "created", rec.scrub_text(m.created))
        return pack(_list_text(twin).encode("utf-8"))

    busy: list[int] = []
    post_init = rv.Manifest.__post_init__

    def made_args(self) -> dict:
        rows = self.candidates
        if isinstance(rows, (list, tuple)):
            rows = [rv._row_of(c) if isinstance(c, rv.Candidate) else _unrecordable()
                    for c in rows]
        raw = {"account": self.account,
               "created": rec.scrub_text(self.created) if isinstance(self.created, str)
               else self.created,
               "params": self.params, "coverage": self.coverage, "left_out": self.left_out,
               "candidates": rows, "format": self.format}
        args = plain(_jsonable(raw))
        # As JSON it must be the same question: a key or a type that JSON changes is not.
        given = {**raw, "candidates": self.candidates}
        if _outcome(lambda: rv.Manifest(**given)) != _outcome(lambda: _made(args)):
            raise Unrecordable
        return args

    def made(self) -> None:
        if rec.recording and not busy:
            busy.append(1)
            try:
                list_in("make", lambda: {"args": made_args(self)})
            except Exception:  # recording never changes what a test sees
                pass
            finally:
                busy.pop()
        post_init(self)

    rv.Manifest.__post_init__ = made

    load = rv.Manifest.load.__func__

    def loading(cls, path):
        try:
            data = rec.scrub_bytes(Path(path).read_bytes())
            list_in("load", lambda: pack(data))
        except Exception:
            pass
        return load(cls, path)
    rv.Manifest.load = classmethod(loading)

    wrap(rv.render_page, lambda manifest: list_in("page", lambda: {"manifest": listed(manifest)}))

    def answered(path, manifest) -> None:
        data = rec.scrub_bytes(Path(path).read_bytes())
        list_in("answers", lambda: {"manifest": listed(manifest), **pack(data)})
    wrap(rv.read_answers_said, answered)

    # The client: what it answered is kept beside the arguments, and replayed from there.
    live: list[dict] = []
    read_series = rv.read_series

    def reading(client, series_id):
        out = read_series(client, series_id)
        if live:
            info, ticked = out
            live[-1]["series"] = {"name": info.name,
                                  "items": [[i, n] for i, n in info.items.items()],
                                  "ticked": sorted(ticked)}
        return out
    reading.__wrapped__ = read_series
    _replace_everywhere(read_series, reading)

    class Proxy:
        def __init__(self, client, seen):
            self._client, self._seen = client, seen

        def __getattr__(self, name):
            return getattr(self._client, name)

        def account_id(self):
            self._seen["account"] = out = self._client.account_id()
            return out

        def snapshot(self, *a, **kw):
            out = self._client.snapshot(*a, **kw)
            self._seen["snapshot"] = rec.scrub(copy.deepcopy(out))
            return out

    def whole(n) -> int:
        if type(n) is not int:
            raise Unrecordable
        return n

    def pairs(mapping, each) -> list:
        if not isinstance(mapping, dict):
            raise Unrecordable
        out = []
        for key, v in mapping.items():
            if not (isinstance(key, tuple) and len(key) == 2):
                raise Unrecordable
            out.append([whole(key[0]), whole(key[1]), each(v)])
        return out

    def texts(v) -> list:
        if not isinstance(v, list) or not all(type(t) is str for t in v):
            raise Unrecordable
        return v

    def around(original, fn, inputs):
        def wrapper(*a, **kw):
            if not rec.recording:
                return original(*a, **kw)
            seen = {"account": None, "series": None, "snapshot": None}
            a = list(a)
            a[-1] = Proxy(a[-1], seen)  # the client is the last positional argument
            live.append(seen)
            try:
                return original(*a, **kw)
            finally:
                live.pop()
                try:
                    list_in(fn, lambda: {**inputs(*a[:-1], **kw), **seen})
                except Exception:
                    pass
        wrapper.__wrapped__ = original
        _replace_everywhere(original, wrapper)

    around(rv.plan_for_series, "plan_series",
           lambda manifest, answers, series_id, *, answers_sha256=None, said=None: {
               "manifest": listed(manifest), "answers": pairs(answers, lambda x: x),
               "series_id": whole(series_id),
               "answers_sha256": answers_sha256 if answers_sha256 is None
               or type(answers_sha256) is str else _unrecordable(),
               "said": None if said is None else pairs(said, texts)})
    around(rv.plan_for_named, "plan_named", lambda series_id, name, said: {
        "series_id": whole(series_id), "name": name if type(name) is str else _unrecordable(),
        "said": said if type(said) is str else _unrecordable()})
    return listed
