"""Record conformance fixtures for the Swift port while the suite runs.

docs/swift-rebuild.md, section 7: the Python package is the oracle, and a Swift module is
done when it reproduces what Python does. This plugin captures the inputs the existing
tests feed to the pure entry points, and at the end of the session runs each entry point
again on a normalised copy of each distinct input and writes the pair:

    .venv/bin/pytest -q --record-conformance=swift/Fixtures/conformance

(With ``=``: given apart, pytest takes the directory for a test path.)

Nothing changes for a test: every wrapper calls the real function and returns or raises
what it did. Without the option the plugin does nothing at all.

Why outputs are computed again rather than kept: tests stamp files with today's time and
write them under per-run temporary directories. Each input is normalised first (times to
one instant, temporary and home paths to ``/conformance-root``), then the real Python
function runs on it, so every fixture is a true Python input/output pair and two runs
record the same bytes. CI records again and fails if anything differs from what is
committed.

Safety (section 7.1): a fixture that still holds the home directory, the user name, a
pytest temporary path or anything shaped like a token is refused, and the session fails.
The suite never reads a token.

What is recorded (phase 1, WanderModel):

- ``op_key``: an op as its fields, and its ``key`` and ``legacy_key`` (or the error);
- ``basis``: ``basis_of(snapshot, regions)``;
- ``fingerprint``: ``fingerprint(state)``;
- ``validate``: a plan as its fields, and ``validate``'s messages;
- ``plan_file``: the bytes ``Plan.to_json`` writes;
- ``plan_load``: bytes given to ``Plan.load``, and the plan or the message;
- ``list_file``: the bytes ``Stored.to_json`` writes (trips and series lists);
- ``answers_file``: the bytes ``trip_ask._update`` leaves (trips and series answers);
- ``json_of``: bytes given to ``manifest.json_of``, and the value (by the SHA-256 of
  ``json.dumps(value)``) or the message;
- ``regions_touched``: a list of ops as their fields, and ``sorted(regions_touched(ops))``;
- ``journal_name``: a plan's account and basis, and ``apply.journal_name(plan)``.

Phase 2 (the reads, the tiles, the resolver, the command line) is ``conformance_reads.py``
and phase 3 (sources, grading, reviews) ``conformance_review.py``; each says what it
records.

Beside them, ``tests.json`` names, for each kind, the tests whose inputs it holds. The
parity report (``swift/Tools/parity.py``) reads it: a Python test none of whose inputs
reach a Swift fixture is not yet covered in Swift.
"""

from __future__ import annotations

import base64
import copy
import dataclasses
import getpass
import gzip
import hashlib
import json
import os
import re
import sys
import tempfile
from pathlib import Path

ROOT = "/conformance-root"
WHEN = "2026-01-01T00:00:00+00:00"
# ISO instants as the package writes them (datetime.isoformat, aware, any precision).
_INSTANT = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:[+-]\d\d:\d\d|Z)")
_TOKEN = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-"
                    r"[0-9a-fA-F]{12}")


def pack(data: bytes) -> dict:
    """Bytes for a fixture: as they are, or gzipped (with no time in the header) when long.
    Some tests feed megabytes of brackets to find the limits."""
    if len(data) <= 4096:
        return {"bytes": base64.b64encode(data).decode()}
    return {"gzip": base64.b64encode(gzip.compress(data, 9, mtime=0)).decode()}


def unpack(d: dict) -> bytes:
    if "gzip" in d:
        return gzip.decompress(base64.b64decode(d["gzip"]))
    return base64.b64decode(d["bytes"])


def pytest_addoption(parser):
    parser.addoption("--record-conformance", metavar="DIR", default=None,
                     help="record conformance fixtures for the Swift port into DIR")


class Recorder:
    def __init__(self, out: Path):
        self.out = out
        self.inputs: dict[str, dict[str, object]] = {}
        self.skipped: dict[str, int] = {}
        self.roots: list[str] = []
        self.recording = True
        self.test: str | None = None
        self.by_test: dict[str, set[str]] = {}

    # -- capture ----------------------------------------------------------------------

    def add(self, name: str, value: object) -> None:
        if not self.recording:  # finish() runs the same functions again
            return
        try:
            text = json.dumps(value, ensure_ascii=True, allow_nan=True)
        except (TypeError, ValueError):
            self.skipped[name] = self.skipped.get(name, 0) + 1
            return
        digest = hashlib.sha256(text.encode()).hexdigest()
        self.inputs.setdefault(name, {}).setdefault(digest, json.loads(text))
        if self.test:
            self.by_test.setdefault(name, set()).add(self.test)

    def add_bytes(self, name: str, data: bytes, **extra) -> None:
        self.add(name, {"bytes": base64.b64encode(data).decode(), **extra})

    # -- normalising ------------------------------------------------------------------

    def scrub_text(self, s: str) -> str:
        for root in self.roots:
            s = s.replace(root, ROOT)
        return _INSTANT.sub(WHEN, s)

    def scrub(self, v):
        if isinstance(v, str):
            return self.scrub_text(v)
        if isinstance(v, list):
            return [self.scrub(x) for x in v]
        if isinstance(v, dict):
            return {self.scrub_text(k): self.scrub(x) for k, x in v.items()}
        return v

    def scrub_bytes(self, b: bytes) -> bytes:
        try:
            return self.scrub_text(b.decode("utf-8")).encode("utf-8")
        except UnicodeDecodeError:
            return b

    def unsafe(self, text: str) -> str | None:
        home = os.path.expanduser("~")
        for bad in (home, f"/{getpass.getuser()}/", "pytest-of-", tempfile.gettempdir() + "/"):
            if bad and bad in text:
                return bad
        if _TOKEN.search(text):
            return "a token-shaped string"
        return None

    # -- writing ----------------------------------------------------------------------

    def finish(self) -> None:
        import conformance_reads as reads
        import conformance_review as review

        from wanderfill.plan import manifest
        from wanderfill.plan import model as m

        reads.finish(self)
        self.recording = False
        tmp = Path(tempfile.mkdtemp(prefix="wf-conformance-"))
        self.roots = sorted({str(tmp), *self.roots}, key=len, reverse=True)

        def from_fields(d: dict) -> m.Plan:
            d = copy.deepcopy(d)
            ops = [m.Op(**o) for o in d.pop("ops")]
            return m.Plan(ops=ops, **d)

        def message(exc: BaseException, path: Path, shown: str) -> dict:
            return {"error": type(exc).__name__, "message": str(exc).replace(str(path), shown)}

        def run(name: str, value):
            if name == "op_key":
                op = m.Op(**self.scrub(value))
                out = {}
                for attr in ("key", "legacy_key"):
                    try:
                        out[attr] = getattr(op, attr)
                    except Exception as exc:  # what validate reports as "cannot be keyed"
                        out[attr + "_error"] = f"{type(exc).__name__}: {exc}"
                return dataclasses.asdict(op), out
            if name == "basis":
                value = self.scrub(value)
                return value, m.basis_of(value["snapshot"], value["regions"])
            if name == "fingerprint":
                value = self.scrub(value)
                return value, m.fingerprint(value)
            if name == "validate":
                plan = from_fields(self.scrub(value))
                return dataclasses.asdict(plan), m.validate(plan)
            if name == "plan_file":
                plan = from_fields(self.scrub(value))
                plan.created = WHEN
                return None, plan.to_json().encode("utf-8")
            if name == "regions_touched":
                ops = [m.Op(**o) for o in self.scrub(value)]
                return [dataclasses.asdict(o) for o in ops], sorted(m.regions_touched(ops))
            if name == "journal_name":
                from wanderfill.plan import apply as ap
                value = self.scrub(value)
                plan = m.Plan(account=value["account"], basis=value["basis"])
                return value, ap.journal_name(plan)
            if name == "list_file":
                # Not normalised: the digest inside was taken over this content, and
                # `created`, the one field that changes, was fixed when it was captured.
                return None, unpack(value)
            if name == "answers_file":
                return None, self.scrub_bytes(unpack(value))
            if name == "plan_load":
                data = self.scrub_bytes(unpack(value))
                path = tmp / "plan.json"
                path.write_bytes(data)
                try:
                    out = {"plan": dataclasses.asdict(m.Plan.load(path))}
                    if "created" not in json.loads(data):
                        # Plan.load stamps it with now(): any instant is right.
                        out["plan"]["created"] = WHEN
                        out["created_is_now"] = True
                except Exception as exc:
                    out = message(exc, path, f"{ROOT}/plan.json")
                return pack(data), out
            if name == "json_of":
                data = self.scrub_bytes(unpack(value))
                shown = f"{ROOT}/file.json"
                try:
                    # The value by digest: lists run to megabytes, and Swift writes its
                    # own reading in the same dialect and hashes it.
                    got = manifest.json_of(data, shown, value["what"])
                    text = json.dumps(got, ensure_ascii=True, allow_nan=True)
                    out = {"value_sha256": hashlib.sha256(text.encode()).hexdigest()}
                except Exception as exc:
                    out = {"error": type(exc).__name__, "message": str(exc)}
                return {**pack(data), "what": value["what"]}, out
            raise KeyError(name)

        self.out.mkdir(parents=True, exist_ok=True)
        inventory = {}
        problems = []
        dropped: dict[str, int] = {}
        for name in sorted(self.inputs):
            rows = {}
            for n, raw in enumerate(self.inputs[name].values()):
                if name in reads.KINDS:
                    try:
                        given, out = reads.run(name, self.scrub(raw), tmp, n)
                        out = self.scrub(out)
                    except (reads.Diverged, reads.Unrecordable):
                        dropped[name] = dropped.get(name, 0) + 1
                        continue
                elif name in review.KINDS:
                    try:
                        given, out = review.run(name, raw)  # pure inputs: nothing to normalise
                    except reads.Unrecordable:
                        dropped[name] = dropped.get(name, 0) + 1
                        continue
                else:
                    given, out = run(name, raw)
                if isinstance(out, bytes):
                    row = pack(out)
                    check = out.decode("utf-8", "replace")
                else:
                    row = {"in": given, "out": out}
                    check = json.dumps(row, ensure_ascii=False, allow_nan=True)
                if bad := self.unsafe(check):
                    problems.append(f"{name}: a fixture holds {bad!r}")
                    continue
                line = json.dumps(row, ensure_ascii=True, allow_nan=True, sort_keys=False)
                rows[hashlib.sha256(line.encode()).hexdigest()] = line
            (self.out / f"{name}.jsonl").write_text(
                "".join(rows[k] + "\n" for k in sorted(rows)), encoding="ascii")
            inventory[name] = len(rows)
        (self.out / "tests.json").write_text(json.dumps(
            {k: sorted(v) for k, v in sorted(self.by_test.items())}, indent=1) + "\n")
        (self.out / "inventory.json").write_text(
            json.dumps({"fixtures": inventory}, indent=1, sort_keys=True) + "\n")
        print(f"\nconformance: {sum(inventory.values())} fixtures in {self.out}: "
              + ", ".join(f"{k} {v}" for k, v in inventory.items()), file=sys.stderr)
        if dropped:
            print("conformance: inputs whose second run asked for more, not recorded: "
                  + ", ".join(f"{k} {v}" for k, v in sorted(dropped.items())), file=sys.stderr)
        if self.skipped:
            print("conformance: inputs that are not JSON, not recorded: "
                  + ", ".join(f"{k} {v}" for k, v in sorted(self.skipped.items())),
                  file=sys.stderr)
        if problems:
            raise RuntimeError("conformance fixtures refused:\n" + "\n".join(problems[:20]))


def _replace_everywhere(original, wrapper) -> None:
    """Rebind ``original`` to ``wrapper`` in every module of the package that holds it,
    under whatever name it was imported."""
    for mod_name, mod in list(sys.modules.items()):
        if not mod_name.startswith("wanderfill") or mod is None:
            continue
        for attr, value in list(vars(mod).items()):
            if value is original:
                setattr(mod, attr, wrapper)


def _install(rec: Recorder) -> None:
    import importlib
    import pkgutil

    import wanderfill
    # Import every module first, so every alias of a wrapped function exists to rebind.
    for info in pkgutil.walk_packages(wanderfill.__path__, "wanderfill."):
        try:
            importlib.import_module(info.name)
        except ImportError:  # an optional extra that is not installed
            pass
    from wanderfill.plan import manifest, trip_ask
    from wanderfill.plan import model as m

    key, legacy = m.Op.key.fget, m.Op.legacy_key.fget

    def capture_op(op):
        rec.add("op_key", dataclasses.asdict(op))

    m.Op.key = property(lambda self: (capture_op(self), key(self))[1])
    m.Op.legacy_key = property(lambda self: (capture_op(self), legacy(self))[1])

    def wrap(original, before):
        def wrapper(*a, **kw):
            try:
                before(*a, **kw)
            except Exception:  # recording never changes what a test sees
                pass
            return original(*a, **kw)
        wrapper.__wrapped__ = original
        _replace_everywhere(original, wrapper)
        return wrapper

    wrap(m.basis_of, lambda snapshot, regions: rec.add(
        "basis", {"snapshot": snapshot, "regions": sorted(set(regions))}))
    wrap(m.fingerprint, lambda state: rec.add("fingerprint", state))
    wrap(m.validate, lambda plan: rec.add("validate", dataclasses.asdict(plan)))
    wrap(m.regions_touched, lambda ops: rec.add(
        "regions_touched", [dataclasses.asdict(o) for o in ops]))

    from wanderfill.plan import apply as ap

    wrap(ap.journal_name, lambda plan: rec.add(
        "journal_name", {"account": plan.account, "basis": plan.basis}))
    wrap(manifest.json_of, lambda data, path, what: rec.add_bytes("json_of", data, what=what))

    to_json = m.Plan.to_json
    m.Plan.to_json = lambda self: (rec.add("plan_file", dataclasses.asdict(self)),
                                   to_json(self))[1]

    load = m.Plan.load.__func__

    def plan_load(cls, path):
        try:
            rec.add_bytes("plan_load", Path(path).read_bytes())
        except (OSError, TypeError):
            pass
        return load(cls, path)
    m.Plan.load = classmethod(plan_load)

    stored_json = manifest.Stored.to_json

    def list_json(self):
        twin = copy.copy(self)
        object.__setattr__(twin, "created", WHEN)
        rec.add_bytes("list_file", stored_json(twin).encode("utf-8"))
        return stored_json(self)
    manifest.Stored.to_json = list_json

    update = trip_ask._update

    def answers_update(p, *a, **kw):
        out = update(p, *a, **kw)
        try:
            rec.add_bytes("answers_file", Path(p).read_bytes())
        except OSError:
            pass
        return out
    _replace_everywhere(update, answers_update)

    import conformance_reads
    import conformance_review

    conformance_reads.install(rec, wrap)
    conformance_review.install(rec, wrap)


_recorder: Recorder | None = None


def pytest_runtest_setup(item):
    if _recorder is not None:
        _recorder.test = item.nodeid.split("[", 1)[0]  # parameters can hold addresses


def pytest_runtest_teardown(item):
    if _recorder is not None:
        _recorder.test = None


def pytest_configure(config):
    global _recorder
    out = config.getoption("--record-conformance")
    if not out:
        return
    _recorder = Recorder(Path(out).resolve())
    _install(_recorder)


def pytest_sessionstart(session):
    if _recorder is not None:
        base = session.config._tmp_path_factory.getbasetemp()
        _recorder.roots += [str(base), str(Path(base).resolve()), os.getcwd(),
                            os.path.expanduser("~")]


def pytest_sessionfinish(session, exitstatus):
    if _recorder is not None:
        _recorder.finish()
