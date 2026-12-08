"""The parity report (docs/swift-rebuild.md, sections 7.3 and 15): the Python tests that
nothing in Swift covers yet.

A Python test counts as covered when either

- some of its inputs reached a fixture the Swift suite replays (``tests.json``, written by
  the recorder, ``tests/conformance.py``; a kind in ``pending.json`` is recorded and not
  replayed, and does not count), or
- ``swift/parity.json`` names the Swift test that covers it (``covered``), or says why it
  needs none (``excluded``, with a reason).

This is a measure of reach, and it is generous: a test whose inputs reached a fixture may
also assert things Swift does not do yet (a CLI message, a file left behind). Read the
list as "not yet touched by Swift at all", never as "the rest is done".

    python3 swift/Tools/parity.py           # print the report
    python3 swift/Tools/parity.py --write   # and rewrite swift/parity.txt
    python3 swift/Tools/parity.py --check   # fail if more are uncovered than parity.txt says

Run from the repository root with the package's venv on PATH or as `.venv/bin/python`. It
collects the tests (``pytest --collect-only``), and reads and writes local files only.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / "swift" / "Fixtures" / "conformance"
MAPPING = ROOT / "swift" / "parity.json"
REPORT = ROOT / "swift" / "parity.txt"


def collected() -> set[str]:
    out = subprocess.run([sys.executable, "-m", "pytest", "--collect-only", "-q"], cwd=ROOT,
                         check=True, capture_output=True, text=True).stdout
    return {line.split("[", 1)[0] for line in out.splitlines() if "::" in line}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()

    tests = collected()
    by_kind = json.loads((FIXTURES / "tests.json").read_text())
    # Recorded is not replayed: a kind listed in pending.json has no Swift counterpart yet.
    pending = set(json.loads((FIXTURES / "pending.json").read_text())["pending"])
    replayed = set(json.loads((FIXTURES / "inventory.json").read_text())["fixtures"]) - pending
    reached = {t for kind, ts in by_kind.items() if kind in replayed for t in ts}
    mapping = json.loads(MAPPING.read_text())
    named = set(mapping.get("covered", {}))
    excluded = set(mapping.get("excluded", {}))
    stale = (named | excluded) - tests
    left = sorted(tests - reached - named - excluded)

    per_file = Counter(t.split("::", 1)[0] for t in left)
    total = Counter(t.split("::", 1)[0] for t in tests)
    print(f"parity: {len(tests)} Python tests; {len(tests & reached)} reach a Swift fixture, "
          f"{len(tests & named)} named in parity.json, {len(tests & excluded)} excluded; "
          f"{len(left)} not yet covered")
    for f in sorted(total):
        print(f"  {f}: {per_file[f]} of {total[f]} not yet covered")
    problems = [f"parity.json names {t}, which is not a test" for t in sorted(stale)]

    if args.write:
        REPORT.write_text(f"# Python tests nothing in Swift covers yet: {len(left)}\n"
                          "# Written by swift/Tools/parity.py --write. The number only goes "
                          "down.\n" + "".join(t + "\n" for t in left))
    if args.check and REPORT.exists():
        head = REPORT.read_text().splitlines()[0]
        before = int(head.rsplit(":", 1)[1])
        if len(left) > before:
            problems.append(f"{len(left)} tests are not covered, more than the {before} in "
                            "parity.txt: cover them, exclude them with a reason, or explain")
    for p in problems:
        print("parity:", p, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
