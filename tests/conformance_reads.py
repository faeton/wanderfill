"""Phase 2 of the conformance recorder: reads, the transport under them, tiles, the resolver.

Loaded by ``tests/conformance.py`` (see there for how recording works and why every output
is computed again at the end of the session). What this adds:

- ``read_request``: one read method of ``NomadMania``, called as a test called it, with the
  answers its transport gave. Run again against a transport that replays those answers,
  with the clock fixed: the requests it sends, grouped as section 7.1 of
  docs/swift-rebuild.md says (a ``_many`` batch is a multiset, the rest in order), and what
  it returns or raises. With a cache, the cache's files before and after.
- ``transport_read``: one read through the real ``Transport``, over a scripted wire: each
  attempt's status, body or failure; the requests sent, the pauses between attempts, and
  the value or the error. Writes are not recorded here: they come with WanderWrite.
- ``visit_row``: ``Visit.from_api`` and ``_row_problem`` on one row.
- ``strict_list``: ``strict_ids``, ``series_ticks`` and ``series_items``.
- ``read_fn``: ``yes_delta``, ``summary_of`` and ``age_words``.
- ``tile_math``: ``deg2tile``, ``tile_bounds``, ``neighbourhood``, ``haversine_km``,
  ``_row_lat``.
- ``tile_parse``: bytes, and the layers ``TileReader._parse`` makes of them.
- ``tile_fetch``: what the tile server said, and what ``TileReader._fetch`` reads it as.
- ``tile_reader``: every ``_load`` of one reader in turn: the file on disk before, what
  the server said, the bytes returned, ``failed`` and the file after.
- ``tile_shapes``: one tile's polygons in degrees (``TileReader.polygons``).
- ``series_points``: one tile's series objects.
- ``resolver``: ``from_tiles``, ``resolve``, ``resolve_many``, ``region_extent_km`` and
  ``small_regions``, with every tile the call was shown and whether it had failed.
- ``geocoder_reply``: ``RegionResolver.from_geocoder``.
- ``coord_map``: ``load_coord_map``, ``save_coord_map``, ``valid_only`` and
  ``coord_map_params``.
- ``cli``: ``whoami``, ``export`` and ``state`` through ``cli.main``: the arguments, the
  answers of the transport, and stdout, stderr, the exit status and the file written.

A fixture whose second run asks for something the first did not answer is dropped and
counted (``diverged``); the session prints how many.
"""

from __future__ import annotations

import base64
import contextlib
import copy
import datetime as dt
import hashlib
import inspect
import io
import json
import threading
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

WHEN = "2026-01-01T00:00:00+00:00"
NOW = dt.datetime(2026, 1, 1, tzinfo=dt.timezone.utc)
TODAY = dt.date(2026, 1, 1)
# Not the shape of a real token (a UUID): the recorder refuses anything that is.
TOKEN = "synthetic-token-for-conformance-0001"
PER_FN = 300  # distinct inputs kept for one pure function


class Diverged(Exception):
    """The second run asked for what the first was never answered."""


class Unrecordable(Exception):
    """An input that cannot be written down as JSON."""


def b64(data: bytes) -> str:
    """Bytes for a fixture. A gzip header holds the time it was made, which a test's
    ``gzip.compress`` sets to now: it is set to 0, which changes nothing else of it."""
    if data[:2] == b"\x1f\x8b" and len(data) >= 10:
        data = data[:4] + bytes(4) + data[8:]
    return base64.b64encode(data).decode()


def unb64(text: str) -> bytes:
    return base64.b64decode(text)


def plain(value):
    """``value`` as JSON holds it, or Unrecordable."""
    try:
        return json.loads(json.dumps(value, allow_nan=True))
    except (TypeError, ValueError):
        raise Unrecordable from None


def in_order(values) -> list:
    """A set as a list in one order, whatever it holds: by its JSON text."""
    return sorted((plain(v) for v in values), key=lambda v: json.dumps(v, sort_keys=True))


def error_of(exc: BaseException) -> dict:
    from wanderfill.api.errors import WanderfillError

    out = {"error": type(exc).__name__, "message": str(exc)}
    if not isinstance(exc, WanderfillError):
        # KeyError, TypeError and the like: Python fell over a reply of another shape.
        # Swift must fail there too, in its own words.
        out["accidental"] = True
    return out


# -- time, fixed -------------------------------------------------------------------------


class _Date(dt.date):
    @classmethod
    def today(cls):
        return cls(TODAY.year, TODAY.month, TODAY.day)


class _Datetime(dt.datetime):
    @classmethod
    def now(cls, tz=None):
        return NOW if tz is not None else NOW.replace(tzinfo=None)


class _FixedTime:
    """The ``datetime`` module with ``date.today`` and ``datetime.now`` fixed."""

    date, datetime = _Date, _Datetime

    def __getattr__(self, name):
        return getattr(dt, name)


@contextlib.contextmanager
def fixed_time():
    from wanderfill.api import cache as cache_mod
    from wanderfill.api import client as client_mod

    was = client_mod.dt, cache_mod._now
    client_mod.dt, cache_mod._now = _FixedTime(), lambda: NOW
    try:
        yield
    finally:
        client_mod.dt, cache_mod._now = was


# -- reads of the client -----------------------------------------------------------------

READS = (
    "status", "status_quick", "settings", "profile", "account_id", "home_regions", "regions",
    "megaregions", "countries", "yes_scores", "visited_region_ids", "visited_dare_ids",
    "visited_country_ids", "region_years", "visits_for_region", "visits_for_regions",
    "region_at", "kye", "kye_ticked", "tcc", "visited_tcc_ids", "trip_listing",
    "trips_for_year", "trip", "series_list", "series_tick_counts", "series", "series_ticked",
    "snapshot", "_visits_strict", "_dare_strict",
)
SURFACES = ("webapi", "ajax_json", "ajax_text")
_MISSING = object()


def _visit(v) -> dict:
    return {"id": v.id, "region": v.region,
            "date_from": v.date_from.isoformat() if v.date_from else None,
            "date_to": v.date_to.isoformat() if v.date_to else None,
            "quality": v.quality, "trip_id": v.trip_id}


def result_of(method: str, out):
    """What a read returned, as JSON: a set in one order, a visit as its fields."""
    if method in ("visits_for_region", "_visits_strict"):
        return [_visit(v) for v in out]
    if method == "visits_for_regions":
        return {str(r): [_visit(v) for v in vs] for r, vs in out.items()}
    if isinstance(out, (set, frozenset)):
        return in_order(out)
    return plain(out)


def _arguments(sig: inspect.Signature, self, a, kw) -> dict:
    bound = sig.bind(self, *a, **kw)
    bound.apply_defaults()
    args = dict(bound.arguments)
    args.pop("self")
    for name, v in list(args.items()):
        if isinstance(v, dt.date):
            args[name] = v.isoformat()
        elif name == "regions" and v is not None:
            args[name] = in_order(set(v))
        elif name == "span":
            args[name] = list(v)
    return plain(args)


def _cache_files(cache, now: dt.datetime) -> dict:
    """The cache's files, each stamp this run wrote moved so that ``now`` is NOW, to the hour.

    Within a test a file is written a moment before it is read, or a month before (the
    test moves the clock): to the hour that is the same from run to run. A stamp that is
    near neither the real clock nor the test's was typed into the test, and is kept as it
    is: moved with the others, it would be another one every hour.
    """
    real = dt.datetime.now(dt.timezone.utc)

    def moved(text):
        try:
            stamp = dt.datetime.fromisoformat(text)
            if not any(abs((stamp - ref).total_seconds()) < 3600 for ref in (now, real)):
                return text
            hours = round((stamp - now).total_seconds() / 3600)
        except (TypeError, ValueError):
            return text
        return (NOW + dt.timedelta(hours=hours)).isoformat()

    out = {}
    root = Path(cache.root)
    for path in sorted(root.iterdir()) if root.is_dir() else ():
        if not path.is_file() or path.name.startswith("."):
            continue
        data = path.read_bytes()
        try:
            body = json.loads(data)
            if isinstance(body, dict) and "saved" in body:
                body["saved"] = moved(body["saved"])
            elif isinstance(body, dict):
                for entry in body.values():
                    if isinstance(entry, dict) and "saved" in entry:
                        entry["saved"] = moved(entry["saved"])
            data = json.dumps(body, separators=(",", ":")).encode()
        except ValueError:
            pass
        out[path.name] = b64(data)
    return out


def _restore(t, saved: dict) -> None:
    for surface, was in saved.items():
        if was is _MISSING:
            delattr(t, surface)
        else:
            setattr(t, surface, was)


class Capture:
    def __init__(self):
        self.calls: list[dict] = []
        self.ok = True
        self.lock = threading.Lock()

    def tracer(self, surface: str, fn):
        def traced(action, /, **fields):  # a legacy call has a field named action
            call = {"surface": surface, "action": action}
            try:
                call["fields"] = plain(fields)
            except Unrecordable:
                self.ok = False
            try:
                reply = fn(action, **fields)
            except BaseException as exc:
                call["raises"] = _raised(exc)
                if call["raises"] is None:
                    self.ok = False
                with self.lock:
                    self.calls.append(call)
                raise
            try:
                call["reply"] = plain(reply)
            except Unrecordable:
                self.ok = False
            with self.lock:
                self.calls.append(call)
            return reply
        return traced


def _raised(exc: BaseException) -> dict | None:
    """An exception a transport raised, so that it can be raised again."""
    from wanderfill.api.errors import ApiError

    # A ValueError is what a strict read takes for "not JSON", whatever its own name.
    out = {"type": type(exc).__name__, "message": str(exc),
           "value_error": isinstance(exc, ValueError)}
    if isinstance(exc, ApiError):
        try:
            out |= {"action": plain(exc.action), "description": plain(exc.description),
                    "payload": plain(exc.payload)}
        except Unrecordable:
            return None
    elif not isinstance(exc, Exception):
        return None  # KeyboardInterrupt, SystemExit: not a read's answer
    return out


def _raise_again(raised: dict):
    from wanderfill.api import errors

    kind = getattr(errors, raised["type"], None)
    if kind is not None and issubclass(kind, errors.ApiError):
        raise kind(raised["action"], raised["description"], raised["payload"])
    if kind is not None:
        raise kind(raised["message"])
    # Anything else by its name and its words: a KeyError's are not its argument.
    base = ValueError if raised["value_error"] else Exception
    raise type(raised["type"], (base,), {"__str__": lambda self: raised["message"]})()


def _key(surface: str, action, fields) -> str:
    return json.dumps([surface, action, fields], sort_keys=True)


class Replay:
    """A transport that answers as the first run was answered, and notes what it is asked."""

    def __init__(self, calls: list[dict], lang: str):
        self.token, self.lang = "fake", lang
        self.queues: dict[str, list[dict]] = {}
        for c in calls:
            self.queues.setdefault(_key(c["surface"], c["action"], c["fields"]), []).append(c)
        self.groups: list[dict] = []
        self.batch: list[dict] | None = None
        self.lock = threading.Lock()

    def _answer(self, surface, action, fields):
        fields = plain(fields)
        with self.lock:
            queue = self.queues.get(_key(surface, action, fields))
            if not queue:
                raise Diverged
            call = queue.pop(0)
            said = {"surface": surface, "action": action, "fields": fields,
                    "body": urllib.parse.urlencode(
                        {k: v for k, v in fields.items() if v is not None})}
            said |= {k: copy.deepcopy(call[k]) for k in ("reply", "raises") if k in call}
            if self.batch is not None:
                self.batch.append(said)
            else:
                self.groups.append({"batch": False, "calls": [said]})
        if "raises" in call:
            _raise_again(call["raises"])
        return copy.deepcopy(call["reply"])

    def many(self, label, fn, items):
        """``NomadMania._many`` for the second run: every item is asked for, as a pool
        asks, and the requests are one batch, in no order. Of several failures the pool
        raises whichever finished first; here it is the first by position, so that two
        runs record the same one. Swift does the same."""
        self.batch = []
        out, failed = [], None
        try:
            for item in items:
                try:
                    out.append(fn(item))
                except Diverged:
                    raise
                except Exception as exc:
                    failed = failed or exc
            if failed is not None:
                raise failed
            return out
        finally:
            calls = sorted(self.batch, key=lambda s: json.dumps(s, sort_keys=True))
            self.batch = None
            if calls:
                self.groups.append({"batch": True, "calls": calls})

    def webapi(self, action, **fields):
        return self._answer("webapi", action, fields)

    def ajax_json(self, path, **fields):
        return self._answer("ajax_json", path, fields)

    def ajax_text(self, path, **fields):
        return self._answer("ajax_text", path, fields)


def run_read(value: dict, tmp: Path, n: int):
    from wanderfill.api.cache import ReadCache
    from wanderfill.api.client import NomadMania

    t = Replay(value["calls"], value["lang"])
    cache = None
    if value["cache"] is not None:
        root = tmp / f"cache-{n}"
        root.mkdir()
        for name, data in value["cache"]["files"].items():
            (root / name).write_bytes(unb64(data))
        cache = ReadCache(root, refresh=value["cache"]["refresh"])
    c = NomadMania("fake", transport=t, cache=cache)
    c._many = t.many

    args = dict(value["args"])
    if "today" in args and args["today"] is not None:
        args["today"] = dt.date.fromisoformat(args["today"])
    if "span" in args:
        args["span"] = tuple(args["span"])
    if value["method"] == "visits_for_regions" and args.get("summaries") is not None:
        args["summaries"] = {int(k): v for k, v in args["summaries"].items()}
    with fixed_time():
        try:
            out = {"value": result_of(value["method"], getattr(c, value["method"])(**args))}
        except Diverged:
            raise
        except Exception as exc:
            out = error_of(exc)
    result = {"trace": t.groups, "result": out}
    if cache is not None:
        result["cache_after"] = {
            "files": {p.name: b64(p.read_bytes()) for p in sorted(cache.root.iterdir())
                      if p.is_file() and not p.name.startswith(".")},
            "notes": list(cache.notes), "served_catalogue": cache.served_catalogue}
    given = {k: value[k] for k in ("method", "args", "lang", "cache")}
    return given, result


# -- the transport, over a scripted wire ---------------------------------------------------


class _Body:
    """A response whose body is read once, by the recorder, and handed on."""

    def __init__(self, resp, log: list):
        self.resp, self.log = resp, log

    def __enter__(self):
        self.resp.__enter__()
        return self

    def __exit__(self, *a):
        return self.resp.__exit__(*a)

    def read(self):
        try:
            raw = self.resp.read()
        except Exception as exc:
            self.log.append({"error": type(exc).__name__, "message": str(exc)})
            raise
        self.log.append({"status": 200, "body": b64(raw)})
        return raw


def _http_error(exc: urllib.error.HTTPError) -> dict:
    where = exc.headers.get("Location") if exc.headers is not None else None
    return {"status": exc.code, "reason": str(exc.reason), "location": where}


def run_transport(value: dict):
    from wanderfill.api import transport as tr

    answers = list(value["answers"])
    requests, sleeps = [], []

    def open_(req, timeout):
        if not answers:
            raise Diverged
        requests.append({
            "url": req.full_url, "method": req.get_method(),
            # Its address holds a user name, which the recorder takes for a home path.
            "headers": {k.lower(): "{user-agent}" if v == tr.USER_AGENT else v
                        for k, v in sorted(req.header_items())},
            "body": req.data.decode()})
        answer = answers.pop(0)
        if "error" in answer:
            raise type("Lost", (Exception,), {})(answer["message"])
        if answer["status"] != 200:
            headers = {"Location": answer["location"]} if answer.get("location") else {}
            raise urllib.error.HTTPError(req.full_url, answer["status"], answer["reason"],
                                         headers, None)
        return contextlib.closing(io.BytesIO(unb64(answer["body"])))

    t = tr.Transport(token=TOKEN, lang=value["lang"], retries=value["retries"],
                     keep_alive=False)
    t.read_limiter.wait = lambda: None
    was = tr._open, tr.time.sleep
    tr._open, tr.time.sleep = open_, sleeps.append
    try:
        try:
            out = {"value": plain(getattr(t, value["surface"])(value["action"],
                                                              **value["fields"]))}
        except Diverged:
            raise
        except Exception as exc:
            out = error_of(exc)
            if TOKEN in out["message"]:
                raise RuntimeError("the token is in an error's words") from None
    finally:
        tr._open, tr.time.sleep = was
    given = {k: value[k] for k in ("surface", "action", "fields", "lang", "retries", "answers")}
    given["token"] = TOKEN
    return given, {"requests": requests, "sleeps": sleeps, "result": out,
                   "traffic": [t.traffic.requests, t.traffic.wire_bytes]}


# -- tiles ---------------------------------------------------------------------------------


class _Stub:
    def __init__(self, body: bytes):
        self.body = body

    def read(self):
        return self.body

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


@contextlib.contextmanager
def tile_server(answers: list[dict]):
    """``urlopen`` answering in turn; Diverged when it is asked once too often."""
    def urlopen(req, timeout=None):
        if not answers:
            raise Diverged
        answer = answers.pop(0)
        if "error" in answer:
            raise type("Lost", (Exception,), {})(answer["error"])
        if "body" not in answer:
            raise urllib.error.HTTPError(req.full_url, answer["status"], "scripted", {}, None)
        return _Stub(unb64(answer["body"]))

    was = urllib.request.urlopen
    urllib.request.urlopen = urlopen
    try:
        yield
    finally:
        urllib.request.urlopen = was


def _fetched(out) -> dict:
    if out is None:
        return {"failed": True}
    return {"bytes": b64(out)} if out else {"absent": True}


def run_tile_fetch(value: dict, tmp: Path):
    from wanderfill.geo.tiles import TileReader

    with tile_server([copy.deepcopy(value["answer"])]):
        return value, _fetched(TileReader(tmp / "fetch")._fetch("regions", 10, 1, 1))


def run_tile_reader(value: dict, tmp: Path, n: int):
    from wanderfill.geo.tiles import TileReader

    reader = TileReader(tmp / f"reader-{n}")
    steps = []
    for step in value["steps"]:
        layer, z, x, y = step["key"]
        path = reader.cache / layer / str(z) / str(x) / f"{y}.pbf"
        if step["disk"] is None:
            path.unlink(missing_ok=True)
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(unb64(step["disk"]))
        answers = copy.deepcopy(step["answers"])
        with tile_server(answers):
            data, tile = reader._load(layer, z, x, y)
        if answers:
            raise Diverged
        steps.append({"bytes": b64(data), "layers": len(tile),
                      "failed": sorted(list(k) for k in reader.failed),
                      "disk": b64(path.read_bytes()) if path.exists() else None})
    return value, steps


def replay_reader(tiles: dict, events: list, tmp: Path):
    """A reader whose tiles are the ones a call was shown, in the order it was shown them.

    Nothing is kept in memory from one question to the next (``memo=0``), so each
    ``shapes`` is one event, as it was for the reader that was watched.
    """
    from wanderfill.geo.tiles import TileReader

    class Shown(TileReader):
        def _load(self, layer, z, x, y):
            key = (layer, z, x, y)
            queue = self.shown.get(key)
            if not queue:
                raise Diverged
            n, failed = queue.pop(0) if len(queue) > 1 else queue[0]
            (self.failed.add if failed else self.failed.discard)(key)
            data = unb64(tiles[str(n)])
            return data, self._parse(data) or {}

    reader = Shown(tmp, memo=0)
    reader.shown = {}
    for layer, z, x, y, n, failed in events:
        reader.shown.setdefault((layer, z, x, y), []).append((n, failed))
    return reader


def _resolution(r) -> dict:
    return {"lat": r.lat, "lon": r.lon, "region": r.region, "method": r.method,
            "distance_deg": r.distance_deg, "stale": r.stale}


def run_resolver(value: dict, tmp: Path, n: int):
    from wanderfill.geo import resolve as rs

    reader = replay_reader(value["tiles"], value["events"], tmp / f"shown-{n}")
    a = value["args"]
    fn = value["fn"]
    try:
        if fn in ("region_extent_km", "small_regions"):
            if fn == "region_extent_km":
                out = {"value": rs.region_extent_km(reader, a["lat"], a["lon"], a["region"],
                                                    zoom=a["zoom"], layer=a["layer"])}
            else:
                got = rs.small_regions(
                    reader, {int(k): tuple(v) for k, v in a["candidates"].items()},
                    threshold_km=a["threshold_km"], zoom=a["zoom"])
                out = {"value": sorted(got)}
            return value, out
        resolver = rs.RegionResolver(
            {r: {} for r in value["catalogue"]}, reader=reader, zoom=value["zoom"],
            tolerance_deg=value["tolerance"], layer=value["layer"])
        if fn == "from_tiles":
            out = {"value": _resolution(resolver.from_tiles(a["lat"], a["lon"], ring=a["ring"]))}
        elif fn == "resolve":
            out = {"value": _resolution(resolver.resolve(a["lat"], a["lon"], a["geocoded"]))}
        else:
            got = resolver.resolve_many([tuple(c) for c in a["coords"]])
            out = {"value": [_resolution(r) for _, r in sorted(got.items())]}
        out["unknown_ids"] = sorted(resolver.unknown_ids)
    except Diverged:
        raise
    except Exception as exc:
        out = error_of(exc)
    return value, out


def run_tile_shapes(value: dict, tmp: Path, n: int):
    from shapely.geometry import mapping

    z, x, y, data = value["args"]
    reader = replay_reader({"0": data}, [["regions", z, x, y, 0, False]], tmp / f"shapes-{n}")
    out = [{"properties": plain(props), "geometry": plain(mapping(geom))}
           for props, geom in reader.polygons("regions", z, x, y)]
    return value, out


def run_series_points(value: dict, tmp: Path, n: int):
    z, x, y = value["z"], value["x"], value["y"]
    reader = replay_reader({"0": value["bytes"]}, [["series2", z, x, y, 0, False]],
                           tmp / f"points-{n}")
    try:
        out = {"value": [{"id": p.id, "series_id": p.series_id, "name": p.name, "lat": p.lat,
                          "lon": p.lon} for p in reader.series_points(z, x, y)]}
    except Exception as exc:
        out = error_of(exc)
    return value, out


def run_coord_map(value: dict, tmp: Path):
    from wanderfill.geo import resolve as rs

    def rows(resolutions):
        return [_resolution(r) for _, r in sorted(resolutions.items())]

    def made(items):
        return {(r["lat"], r["lon"]): rs.Resolution(
            r["lat"], r["lon"], r["region"], r["method"], r["distance_deg"], r["stale"])
            for r in items}

    path = tmp / "coords.json"
    fn = value["fn"]
    try:
        if fn == "load":
            path.write_bytes(unb64(value["bytes"]))
            out = {"value": rows(rs.load_coord_map(path))}
        elif fn == "params":
            path.write_bytes(unb64(value["bytes"]))
            out = {"value": plain(rs.coord_map_params(path))}
        elif fn == "save":
            rs.save_coord_map(path, made(value["resolutions"]), value["params"])
            out = {"bytes": b64(path.read_bytes())}
        else:
            got = rs.valid_only(made(value["resolutions"]), {r: {} for r in value["catalogue"]})
            out = {"value": rows(got)}
    except Exception as exc:
        out = error_of(exc)
    return value, out


# -- the small functions -------------------------------------------------------------------


def run_fn(name: str, value: dict):
    from wanderfill.api import cache as cache_mod
    from wanderfill.api import client as cl
    from wanderfill.geo import tiles

    fn, a = value["fn"], value["args"]
    try:
        if name == "tile_math":
            out = getattr(tiles, fn)(*a)
            out = sorted(list(t) for t in out) if isinstance(out, set) else plain(out)
        elif name == "strict_list":
            out = sorted(getattr(cl, fn)(*a))
        elif fn == "yes_delta":
            with fixed_time():
                out = cl.yes_delta(a[0], a[1], today=dt.date.fromisoformat(a[2]) if a[2] else None)
        elif fn == "summary_of":
            out = plain(cache_mod.summary_of(a[0]))
        else:
            out = cache_mod.age_words(dt.datetime.fromisoformat(a[0]),
                                      dt.datetime.fromisoformat(a[1]))
        return value, {"value": out}
    except Exception as exc:
        return value, error_of(exc)


def run_visit_row(value: dict):
    from wanderfill.api import client as cl

    try:
        out = {"visit": _visit(cl.Visit.from_api(value["raw"], value["region"]))}
        plain(out)
    except Unrecordable:
        raise
    except Exception as exc:
        out = error_of(exc)
    try:
        out["problem"] = cl._row_problem(value["raw"])
    except Exception as exc:
        out["problem_error"] = type(exc).__name__
    return value, out


def run_tile_parse(value: dict):
    from wanderfill.geo.tiles import TileReader

    tile = TileReader._parse(unb64(value["bytes"]))
    return value, {"tile": None if tile is None else plain(tile)}


def run_geocoder(value: dict):
    from wanderfill.geo import resolve as rs

    resolver = rs.RegionResolver({r: {} for r in value["catalogue"]}, reader=object())
    try:
        return value, {"value": resolver.from_geocoder(value["raw"])}
    except Exception as exc:
        return value, error_of(exc)


# -- the command line ----------------------------------------------------------------------

CLI = ("whoami", "export", "state")


def run_cli(value: dict, tmp: Path, n: int):
    """One command, its client answering as it was answered, its files under a fixed name."""
    from wanderfill.api.client import NomadMania
    from wanderfill.cli import common
    from wanderfill.cli import main as cli

    t = Replay(value["calls"], "en")
    work = tmp / f"cli-{n}"
    work.mkdir()
    argv = [a.replace("{out}", str(work)) for a in value["argv"]]

    def client(args, **kw):
        c = NomadMania("fake", transport=t)
        c._many = t.many
        return c

    was = common._client
    common._client = client
    out, err = io.StringIO(), io.StringIO()
    raised = None
    try:
        with fixed_time(), contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                status = cli.main(argv)
            except SystemExit as exc:
                status = exc.code if isinstance(exc.code, int) else 1
            except Diverged:
                raise
            except Exception as exc:  # a traceback: Python fell over a reply
                status, raised = None, type(exc).__name__
    finally:
        common._client = was
    files = {p.name: b64(p.read_bytes()) for p in sorted(work.iterdir()) if p.is_file()}
    shown = str(work)
    return {"argv": value["argv"]}, {
        "trace": t.groups, "status": status, "raised": raised,
        "stdout": out.getvalue().replace(shown, "{out}"),
        "stderr": err.getvalue().replace(shown, "{out}"), "files": files}


# -- one fixture ---------------------------------------------------------------------------

KINDS = ("read_request", "transport_read", "visit_row", "strict_list", "read_fn", "tile_math",
         "tile_parse", "tile_fetch", "tile_reader", "tile_shapes", "series_points", "resolver",
         "geocoder_reply", "coord_map", "cli")


def run(name: str, value: dict, tmp: Path, n: int):
    """``(given, out)`` for one captured input; Diverged or Unrecordable to leave it out."""
    if name == "read_request":
        return run_read(value, tmp, n)
    if name == "transport_read":
        return run_transport(value)
    if name == "visit_row":
        return run_visit_row(value)
    if name in ("strict_list", "read_fn", "tile_math"):
        return run_fn(name, value)
    if name == "tile_parse":
        return run_tile_parse(value)
    if name == "tile_fetch":
        return run_tile_fetch(value, tmp)
    if name == "tile_reader":
        return run_tile_reader(value, tmp, n)
    if name == "tile_shapes":
        return run_tile_shapes(value, tmp, n)
    if name == "series_points":
        return run_series_points(value, tmp, n)
    if name == "resolver":
        return run_resolver(value, tmp, n)
    if name == "geocoder_reply":
        return run_geocoder(value)
    if name == "coord_map":
        return run_coord_map(value, tmp)
    if name == "cli":
        return run_cli(value, tmp, n)
    raise KeyError(name)


# -- capture -------------------------------------------------------------------------------


def install(rec, wrap) -> None:
    """Wrap what phase 2 records. ``wrap(original, before)`` is conformance.py's."""
    from wanderfill.api import cache as cache_mod
    from wanderfill.api import client as cl
    from wanderfill.api import transport as tr
    from wanderfill.cli import common
    from wanderfill.cli import main as cli
    from wanderfill.geo import resolve as rs
    from wanderfill.geo import tiles

    state = threading.local()
    counts: dict[str, int] = {}
    real_reader = tiles.TileReader  # a test may put something else under that name

    def few(kind: str, fn: str, args) -> None:
        """A pure function's input, up to PER_FN distinct ones for each function."""
        try:
            value = {"fn": fn, "args": plain(list(args))}
        except Unrecordable:
            return
        digest = hashlib.sha256(json.dumps(value).encode()).hexdigest()
        seen = rec.inputs.get(kind, {})
        if digest not in seen and counts.get(fn, 0) >= PER_FN:
            return
        if digest not in seen:
            counts[fn] = counts.get(fn, 0) + 1
        rec.add(kind, value)

    # ---- reads of the client

    def read_method(name: str, original):
        sig = inspect.signature(original)

        def wrapper(self, *a, **kw):
            if not rec.recording or getattr(state, "reading", False):
                return original(self, *a, **kw)
            t = self.t
            cap = Capture()
            saved = {}
            try:
                args = _arguments(sig, self, a, kw)
                value = {"method": name, "args": args, "lang": getattr(t, "lang", "en"),
                         "cache": None}
                if self.cache is not None:
                    value["cache"] = {"refresh": bool(self.cache.refresh),
                                      "files": _cache_files(self.cache, cache_mod._now())}
                for surface in SURFACES:
                    fn = getattr(t, surface, None)
                    if fn is not None:
                        saved[surface] = t.__dict__.get(surface, _MISSING)
                        setattr(t, surface, cap.tracer(surface, fn))
            except Exception:  # an argument that is not JSON, a transport that takes no tracer
                _restore(t, saved)
                return original(self, *a, **kw)
            state.reading = True
            try:
                return original(self, *a, **kw)
            finally:
                state.reading = False
                _restore(t, saved)
                if cap.ok:
                    value["calls"] = cap.calls
                    rec.add("read_request", value)
        wrapper.__wrapped__ = original
        return wrapper

    for name in READS:
        setattr(cl.NomadMania, name, read_method(name, getattr(cl.NomadMania, name)))

    from_api = cl.Visit.from_api.__func__

    def visit_from_api(cls, raw, region):
        if rec.recording:
            rec.add("visit_row", {"raw": raw, "region": region})
        return from_api(cls, raw, region)
    cl.Visit.from_api = classmethod(visit_from_api)

    wrap(cl.strict_ids, lambda action, values: few("strict_list", "strict_ids", [action, values]))
    wrap(cl.series_ticks, lambda action, data: few("strict_list", "series_ticks",
                                                   [action, data]))
    wrap(cl.series_items, lambda action, data: few("strict_list", "series_items",
                                                   [action, data]))
    wrap(cl.yes_delta, lambda current, year, today=None: few(
        "read_fn", "yes_delta", [current, year, today.isoformat() if today else None]))
    wrap(cache_mod.summary_of, lambda row: few("read_fn", "summary_of", [row]))
    wrap(cache_mod.age_words, lambda saved, now=None: few(
        "read_fn", "age_words", [saved.isoformat(), (now or cache_mod._now()).isoformat()]))

    # ---- the transport

    def surface(name: str, original):
        def wrapper(self, action, /, **fields):
            write = self._is_write(action) or (
                name == "ajax_json" and self._is_write(str(fields.get("action", ""))))
            if not rec.recording or write or getattr(state, "wire", None) is not None:
                return original(self, action, **fields)
            state.wire = log = []
            try:
                return original(self, action, **fields)
            finally:
                state.wire = None
                with contextlib.suppress(Unrecordable):
                    rec.add("transport_read", {
                        "surface": name, "action": action, "fields": plain(fields),
                        "lang": self.lang, "retries": self.retries, "answers": plain(log)})
        return wrapper

    tr.Transport.webapi = surface("webapi", tr.Transport.webapi)
    tr.Transport.ajax_json = surface("ajax_json", tr.Transport.ajax_json)

    opened = tr._open

    def open_(req, timeout):
        log = getattr(state, "wire", None)
        if log is None:
            return opened(req, timeout=timeout)
        try:
            resp = opened(req, timeout=timeout)
        except urllib.error.HTTPError as exc:
            log.append(_http_error(exc))
            raise
        except Exception as exc:
            log.append({"error": type(exc).__name__, "message": str(exc)})
            raise
        return _Body(resp, log)
    tr._open = open_

    pooled = tr.Transport._read_pooled

    def read_pooled(self, url, body, headers):
        log = getattr(state, "wire", None)
        if log is None:
            return pooled(self, url, body, headers)
        try:
            raw, enc = pooled(self, url, body, headers)
        except urllib.error.HTTPError as exc:
            log.append(_http_error(exc))
            raise
        except Exception as exc:
            log.append({"error": type(exc).__name__, "message": str(exc)})
            raise
        log.append({"status": 200, "body": b64(raw)})
        return raw, enc
    tr.Transport._read_pooled = read_pooled

    # ---- tiles

    wrap(tiles.deg2tile, lambda lat, lon, z: few("tile_math", "deg2tile", [lat, lon, z]))
    wrap(tiles.tile_bounds, lambda x, y, z: few("tile_math", "tile_bounds", [x, y, z]))
    wrap(tiles.neighbourhood, lambda lat, lon, z, ring=1: few(
        "tile_math", "neighbourhood", [lat, lon, z, ring]))
    wrap(tiles.haversine_km, lambda *a: few("tile_math", "haversine_km", a))
    wrap(tiles._row_lat, lambda y, z: few("tile_math", "_row_lat", [y, z]))

    parse = tiles.TileReader._parse

    def parse_(data):
        if rec.recording:
            rec.add("tile_parse", {"bytes": b64(data)})
        return parse(data)
    tiles.TileReader._parse = staticmethod(parse_)

    readers: dict[int, list] = {}
    reader_tests: dict[int, set] = {}
    shadow: dict[tuple, bytes] = {}
    rec.tile_readers, rec.tile_reader_tests = readers, reader_tests
    init = tiles.TileReader.__init__

    def init_(self, *a, **kw):
        init(self, *a, **kw)
        self._wf = len(readers)
        readers[self._wf] = []
    tiles.TileReader.__init__ = init_

    fetch = tiles.TileReader._fetch

    def fetch_(self, layer, z, x, y):
        if not rec.recording:
            return fetch(self, layer, z, x, y)
        answer: dict = {}
        real = urllib.request.urlopen

        def urlopen(req, timeout=None):
            try:
                with real(req, timeout=timeout) as r:
                    body = r.read()
            except urllib.error.HTTPError as exc:
                answer["status"] = exc.code
                raise
            except Exception as exc:
                answer["error"] = type(exc).__name__
                raise
            answer.update(status=200, body=b64(body))
            return _Stub(body)

        urllib.request.urlopen = urlopen
        try:
            return fetch(self, layer, z, x, y)
        finally:
            urllib.request.urlopen = real
            if answer:
                rec.add("tile_fetch", {"answer": dict(answer)})
                if getattr(state, "fetches", None) is not None:
                    state.fetches.append(dict(answer))
    tiles.TileReader._fetch = fetch_

    load = tiles.TileReader._load

    def load_(self, layer, z, x, y):
        if not rec.recording or not hasattr(self, "_wf"):
            return load(self, layer, z, x, y)
        path = self.cache / layer / str(z) / str(x) / f"{y}.pbf"
        try:
            disk = b64(path.read_bytes())
        except OSError:
            disk = None
        state.fetches = answers = []
        try:
            data, tile = load(self, layer, z, x, y)
        finally:
            state.fetches = None
        shadow[(self._wf, layer, z, x, y)] = data
        readers[self._wf].append({"key": [layer, z, x, y], "disk": disk, "answers": answers})
        if rec.test:
            reader_tests.setdefault(self._wf, set()).add(rec.test)
        return data, tile
    tiles.TileReader._load = load_

    shapes = tiles.TileReader.shapes

    def shapes_(self, layer, z, x, y):
        out = shapes(self, layer, z, x, y)
        if rec.recording and hasattr(self, "_wf"):
            data = shadow.get((self._wf, layer, z, x, y), b"")
            failed = (layer, z, x, y) in self.failed
            shown = getattr(state, "shown", None)
            if shown is not None and shown[0] is self:
                shown[1].append((layer, z, x, y, data, failed))
            if data and not failed:
                few("tile_shapes", "polygons", [z, x, y, b64(data)])
        return out
    tiles.TileReader.shapes = shapes_

    points = tiles.TileReader.series_points

    def points_(self, z, x, y):
        out = list(points(self, z, x, y))
        if rec.recording and hasattr(self, "_wf"):
            data = shadow.get((self._wf, "series2", z, x, y), b"")
            if data:
                rec.add("series_points", {"z": z, "x": x, "y": y, "bytes": b64(data)})
        return iter(out)
    tiles.TileReader.series_points = points_

    # ---- the resolver

    def shown_to(reader, value: dict, call):
        """Run ``call`` and add what the reader was asked for while it ran."""
        if (not rec.recording or getattr(state, "shown", None) is not None
                or not isinstance(reader, real_reader) or not hasattr(reader, "_wf")):
            return call()
        state.shown = (reader, events := [])
        try:
            return call()
        finally:
            state.shown = None
            table: dict[bytes, int] = {}
            value["events"] = [[layer, z, x, y, table.setdefault(data, len(table)), failed]
                               for layer, z, x, y, data, failed in events]
            value["tiles"] = {str(n): b64(data) for data, n in table.items()}
            with contextlib.suppress(Unrecordable):
                rec.add("resolver", plain(value))

    def of(resolver) -> dict | None:
        ids = list(resolver.catalogue)
        if not all(type(i) is int for i in ids):
            return None
        return {"catalogue": sorted(ids), "zoom": resolver.zoom,
                "tolerance": resolver.tolerance, "layer": resolver.layer}

    def resolver_method(name: str, args_of):
        original = getattr(rs.RegionResolver, name)

        def wrapper(self, *a, **kw):
            base = of(self)
            if base is None:
                return original(self, *a, **kw)
            try:
                value = base | {"fn": name, "args": args_of(*a, **kw)}
            except Exception:
                return original(self, *a, **kw)
            return shown_to(self.reader, value, lambda: original(self, *a, **kw))
        setattr(rs.RegionResolver, name, wrapper)

    resolver_method("from_tiles", lambda lat, lon, ring=1: {"lat": lat, "lon": lon, "ring": ring})
    resolver_method("resolve", lambda lat, lon, geocoded=None: {
        "lat": lat, "lon": lon, "geocoded": geocoded})

    many = rs.RegionResolver.resolve_many

    def resolve_many(self, coords, *, on_progress=None):
        coords = list(coords)
        base = of(self)
        if base is None:
            return many(self, coords, on_progress=on_progress)
        value = base | {"fn": "resolve_many", "args": {"coords": [list(c) for c in coords]}}
        return shown_to(self.reader, value,
                        lambda: many(self, coords, on_progress=on_progress))
    rs.RegionResolver.resolve_many = resolve_many

    geocoder = rs.RegionResolver.from_geocoder

    def from_geocoder(self, raw):
        if rec.recording and (base := of(self)) is not None:
            rec.add("geocoder_reply", {"catalogue": base["catalogue"], "raw": raw})
        return geocoder(self, raw)
    rs.RegionResolver.from_geocoder = from_geocoder

    extent, small = rs.region_extent_km, rs.small_regions

    def region_extent_km(reader, lat, lon, region, *, zoom=8, layer="regions"):
        value = {"fn": "region_extent_km", "args": {
            "lat": lat, "lon": lon, "region": region, "zoom": zoom, "layer": layer}}
        return shown_to(reader, value, lambda: extent(reader, lat, lon, region, zoom=zoom,
                                                      layer=layer))

    def small_regions(reader, candidates, *, threshold_km, zoom=8):
        value = {"fn": "small_regions", "args": {
            "candidates": {str(k): list(v) for k, v in candidates.items()},
            "threshold_km": threshold_km, "zoom": zoom}}
        return shown_to(reader, value, lambda: small(reader, candidates,
                                                     threshold_km=threshold_km, zoom=zoom))

    for original, wrapper in ((extent, region_extent_km), (small, small_regions)):
        wrapper.__wrapped__ = original
        for mod in list(__import__("sys").modules.values()):
            if getattr(mod, "__name__", "").startswith("wanderfill"):
                for attr, held in list(vars(mod).items()):
                    if held is original:
                        setattr(mod, attr, wrapper)

    def listed(resolutions) -> list:
        return [_resolution(r) for _, r in sorted(resolutions.items())]

    def loaded(path):
        with contextlib.suppress(OSError):
            rec.add("coord_map", {"fn": "load", "bytes": b64(Path(path).read_bytes())})

    def params(path):
        with contextlib.suppress(OSError):
            rec.add("coord_map", {"fn": "params", "bytes": b64(Path(path).read_bytes())})

    wrap(rs.load_coord_map, loaded)
    wrap(rs.coord_map_params, params)
    wrap(rs.save_coord_map, lambda path, resolutions, params=None: rec.add(
        "coord_map", {"fn": "save", "resolutions": listed(resolutions), "params": params}))
    wrap(rs.valid_only, lambda resolutions, catalogue: rec.add(
        "coord_map", {"fn": "valid", "resolutions": listed(resolutions),
                      "catalogue": sorted(catalogue)}))

    # ---- whoami, export, state

    main = cli.main

    def main_(argv=None):
        if not rec.recording or not argv or argv[0] not in CLI:
            return main(argv)
        made = common._client
        cap = Capture()

        def client(args, **kw):
            c = made(args, **kw)
            try:
                for name in SURFACES:
                    fn = getattr(c.t, name, None)
                    if fn is not None:
                        setattr(c.t, name, cap.tracer(name, fn))
            except Exception:  # not a client with a transport
                cap.ok = False
            return c

        common._client = client
        try:
            return main(argv)
        finally:
            common._client = made
            argv = list(argv)
            if "--out" in argv[:-1]:
                i = argv.index("--out") + 1
                argv[i] = "{out}/" + Path(argv[i]).name
            if cap.ok:
                rec.add("cli", {"argv": argv, "calls": cap.calls})
    main_.__wrapped__ = main
    cli.main = main_


def finish(rec) -> None:
    """What is only known at the end: each reader's loads, as one fixture."""
    for n, steps in rec.tile_readers.items():
        if steps:
            rec.add("tile_reader", {"steps": steps})
            rec.by_test.setdefault("tile_reader", set()).update(rec.tile_reader_tests.get(n, ()))
