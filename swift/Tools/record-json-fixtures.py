"""Record what Python's json module reads and writes, for the Swift JSON spike.

docs/swift-rebuild.md, phase 0: "Canonical JSON in Swift against hand-picked values in every
dialect of section 6". This writes two files under swift/Fixtures/json/:

- cases.json: for each input (raw bytes), what `json.loads` makes of it (or its error), and
  for each dialect the bytes `json.dumps` writes and encodes (or its error);
- floats.txt: one line per double, its bit pattern and `repr`, for the float layout.

It writes local files only, reads no token and sends nothing. Run it from the repository
root with the package's venv; the output is deterministic (seeded), so re-running it on an
unchanged Python gives the same bytes, and a diff means Python's behaviour changed.

    .venv/bin/python swift/Tools/record-json-fixtures.py

The dialects mirror the producers in src/wanderfill; each names its call site. The
conformance recorder of phase 1 replaces this table with recordings of the real calls.
"""

from __future__ import annotations

import base64
import json
import random
import struct
import sys
from pathlib import Path

from wanderfill.plan import manifest

OUT = Path(__file__).resolve().parent.parent / "Fixtures" / "json"


def dumps(**kw):
    return lambda v: json.dumps(v, **kw)


# name -> (text of the value, how the text is encoded, trailing newline)
DIALECTS = {
    # plan/model.py Plan.to_json
    "plan": (dumps(indent=1, ensure_ascii=False), "strict", False),
    # plan/manifest.py List.to_json (the stored list)
    "list": (dumps(indent=1, ensure_ascii=False, allow_nan=False), "strict", False),
    # plan/manifest.py canonical
    "canonical": (manifest.canonical, "strict", False),
    # plan/model.py Op._hash and fingerprint (default=str does not change JSON values)
    "hashMaterial": (dumps(sort_keys=True), "strict", False),
    # plan/apply.py Journal: + "\n", encoded with backslashreplace
    "journal": (dumps(ensure_ascii=False, default=str), "backslashreplace", True),
    # plan/apply.py snapshot and verify files
    "report": (dumps(indent=1, default=str), "strict", False),
    # plan/trip_ask.py answers
    "answers": (dumps(ensure_ascii=False, indent=1), "strict", False),
    # share.py stats.json
    "stats": (dumps(indent=1, ensure_ascii=False), "strict", True),
    # api/client.py regions_json
    "requestBody": (dumps(), "strict", False),
}

VALID = [
    b"null", b"true", b"false", b"0", b"-0", b"1", b"-1", b"9223372036854775807",
    b"-9223372036854775808", b"9223372036854775808", b"-9223372036854775809",
    b"123456789012345678901234567890",
    b"1.0", b"-0.0", b"0.0", b"1e5", b"1E-5", b"0.1", b"1e400", b"-1e400", b"NaN",
    b"Infinity", b"-Infinity", b"2.5e-10", b"1e16", b"1e15", b"123456.789", b"5e-324",
    b"1.7976931348623157e308", b"0.0001", b"0.00001", b"100.0", b"1e22", b"12345678901234567.0",
    b"[0.1, 1e16, 1e15, 123456.789, 5e-324, 1e-5, 0.0001, 100.0, -2.5e-10, 3.0, 1.5e300]",
    rb'"a\"b\\c\/\b\f\n\r\t\u0001\u001f\u007f"',
    '"é 日本 😀    <>&"'.encode(),
    rb'"\ud83d\ude00"', rb'"\ud800"', rb'"\udc00x"', rb'"\ud800A"', rb'"\ud800\ud800"',
    rb'"\udbff\udfff"', rb'"\u00e9e\u0301"',
    "\"é é\"".encode(), b'"\x7f"',
    rb'{"b":1,"a":2,"B":3,"\u00e9":4,"e\u0301":5,"\ud83d\ude00":6,"\uffff":7,"10":8,"9":9,"":10,'
    rb'"\ud800":11,"\ue000":12}',
    b'{"a":1,"b":2,"a":3}', b'{"a":{"z":1,"a":[1,{"c":null,"b":true}]}}',
    b"{}", b"[]", b"[[]]", b'{"a":{}}', b'[{}, [], ""]', b"  \n\t[1 ,\r\n 2 ]  \n",
    b'{"account": 42, "ops": [{"kind": "create_trip", "bucket": "apply", "region": null, '
    b'"regions": [{"id": 570, "quality": 3, "year_from": 2024, "month_from": 1, '
    b'"day_from": 2}], "confidence": 0.0, "label": "Ta\xc5\x9fkent \xe2\x80\x94 trip"}], '
    b'"basis": {"visited": [1, 2, 3], "visits": {"570": [[11, "2024-01-02", "None", 3]]}}, '
    b'"created": "2026-12-07T10:00:00+00:00", "schema": 1}',
]

INVALID = [
    b"", b" ", b"{", b"[", b"[1,]", b'{"a":1,}', b'{"a" 1}', b"{1:2}", b"[1 2]", b'"abc',
    b'"a\x01"', rb'"\x"', rb'"\u12"', rb'"\u12zz"', rb'"\ud800\u12"', b"01", b"-", b"1.", b".5",
    b"tru", b"nul", b"1 2", b"\xef\xbb\xbf{}", b"\xff", b'"\xc3"', b"\xc0\xaf", b"\xed\xa0\x80",
    b"\xe0\x80\x80", b"\xe2\x82x", b"\xe2x", b"\xf4\x90\x80\x80", b"\xf0\x9f\x98", b"[1,2]x",
    b"-Infinityx", b"[-]", b'{"a":}', b'{"a":1 "b":2}', b"[,1]", b'{,"a":1}', b"\n\n  [1,\n 2,]",
    b'"\\', b'"\\u', b"NaNx", b"-NaN", b"+1", b"1e", b"1e+", b"0x10", b"[1]]",
    b"1" * 4301, b"-" + b"1" * 4301,
]


def b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


def case(raw: bytes) -> dict:
    out: dict = {"input": b64(raw)}
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        out["error"] = {"kind": "utf8", "message": str(exc)}
        return out
    try:
        value = json.loads(text)
    except json.JSONDecodeError as exc:
        out["error"] = {"kind": "decode", "message": str(exc)}
        return out
    except ValueError as exc:  # the int digit limit
        out["error"] = {"kind": "value", "message": str(exc)}
        return out
    outputs = {}
    for name, (fn, errors, newline) in DIALECTS.items():
        try:
            s = fn(value) + ("\n" if newline else "")
            outputs[name] = {"bytes": b64(s.encode("utf-8", errors))}
        except (ValueError, UnicodeEncodeError) as exc:
            outputs[name] = {"error": type(exc).__name__, "message": str(exc)}
    out["outputs"] = outputs
    return out


def floats() -> list[str]:
    rng = random.Random(20261207)
    xs: list[float] = []
    for _ in range(10_000):  # every finite bit pattern is as likely
        bits = rng.getrandbits(64)
        x = struct.unpack("<d", struct.pack("<Q", bits))[0]
        if x == x and abs(x) != float("inf"):
            xs.append(x)
    xs += [rng.random() for _ in range(5_000)]
    xs += [rng.uniform(-180, 180) for _ in range(5_000)]  # coordinates
    xs += [round(rng.uniform(-90, 90), rng.randint(0, 7)) for _ in range(5_000)]
    for e in range(-330, 310):
        for m in (1, 2, 5, 9.999999999999999, 1.0000000000000002):
            for x in (float(f"{m}e{e}"), float(f"{m}e{e}") * (1 + 2**-52)):
                xs.append(x)
                xs.append(-x)
    xs += [0.0, -0.0, 5e-324, 2.2250738585072014e-308, 2.225073858507201e-308,
           1.7976931348623157e308, 9007199254740992.0, 9007199254740993.0, 1e16, 9999999999999998.0,
           0.1 + 0.2, 1 / 3, 2 / 3]
    lines = []
    for x in xs:
        if x != x or abs(x) == float("inf"):
            continue
        bits = struct.unpack("<Q", struct.pack("<d", x))[0]
        lines.append(f"{bits:016x} {x!r}")
    return lines


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    cases = [case(raw) for raw in VALID + INVALID]
    doc = {"python": sys.version.split()[0], "cases": cases}
    (OUT / "cases.json").write_text(json.dumps(doc, indent=1) + "\n", encoding="utf-8")
    (OUT / "floats.txt").write_text("\n".join(floats()) + "\n", encoding="ascii")
    print(f"{len(cases)} cases, {sum('error' in c for c in cases)} refused; floats written")
    return 0


if __name__ == "__main__":
    sys.exit(main())
