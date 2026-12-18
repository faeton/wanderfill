"""Reads the answers files the app's review cards wrote, with the Python package (phase 3's exit:
"the phone's answers file has to be read by Python without error").

    PYTHONPATH=src python3 apple/Tools/check-review-answers.py <simulator UDID> [list ...]

Finds the app's Documents/Review on that simulator (`simctl get_app_container`, by UDID, or
on the disk where the simulator is shut down: it is never booted for this),
and for every answers file there reads it as the CLI does, against the list it answers:

- a trips answers file: `TripList.load` and `read_answers`, as `trips plan` does, then
  `questions` as `trips ask` does and `group` as `plan_trips` does before it asks the server;
- a series answers file: `Manifest.load` and `read_answers_said`, as `series plan` does.

The lists default to the made-up ones the UI tests give the app
(apple/App/WanderfillTests/ReviewLists). Reads files only: no account, no network, nothing
written. Exits 1 if any file is refused, or if there is none.
"""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

from wanderfill.plan.review import Manifest, read_answers_said
from wanderfill.plan.trip_ask import questions
from wanderfill.plan.trip_list import TripList, read_answers
from wanderfill.plan.trips import group

ROOT = Path(__file__).resolve().parents[2]
LISTS = ROOT / "apple/App/WanderfillTests/ReviewLists"


def main(udid: str, lists: list[str]) -> int:
    got = subprocess.run(
        ["xcrun", "simctl", "get_app_container", udid, "com.faeton.wanderfill", "data"],
        capture_output=True, text=True)
    if got.returncode == 0:
        review = Path(got.stdout.strip()) / "Documents/Review"
    else:  # a simulator that is shut down keeps its containers on the disk; it is not booted
        found = sorted(Path.home().glob(f"Library/Developer/CoreSimulator/Devices/{udid}/data/"
                                        "Containers/Data/Application/*/Documents/Review"))
        if len(found) != 1:
            print(f"the app's Documents/Review on {udid}: {len(found)} found")
            return 1
        review = found[0]
    known = [Path(p) for p in lists] or sorted(LISTS.glob("*.json"))
    by_sha = {json.loads(p.read_text(encoding="utf-8"))["sha256"][:12]: p for p in known}
    files = sorted(review.glob("*.answers.json"))
    if not files:
        print(f"no answers file in {review}")
        return 1
    bad = 0
    for f in files:
        kind, sha = f.name.split(".")[0].split("-", 1)
        lst = by_sha.get(sha)
        if lst is None:
            print(f"{f.name}: no list here with sha256 {sha}")
            bad += 1
            continue
        try:
            if kind == "trips":
                m = TripList.load(lst)
                answers, digest = read_answers(f, m)
                q = questions(m, answers)
                drafts, not_made = group(m.runs, m.boundaries, answers)
                print(f"{f.name}: read by trips plan's reader, sha256 {digest[:12]}; "
                      f"{len(answers['runs'])} stays and {len(answers['cuts'])} cuts answered, "
                      f"{sum(len(v) for v in answers.get('said', {}).values())} replies kept; "
                      f"done {q['done']}; group makes {len(drafts)} trip(s), "
                      f"{len(not_made)} not made")
                for d in drafts:
                    print(f"   trip {d.date_from} to {d.date_to}: {len(d.rows)} row(s), "
                          f"members {', '.join(d.members)}")
            else:
                m = Manifest.load(lst)
                answers, digest, said = read_answers_said(f, m)
                print(f"{f.name}: read by series plan's reader, sha256 {digest[:12]}; "
                      f"{len(answers)} items answered: "
                      + ", ".join(f"{s}:{i}={a.value if hasattr(a, 'value') else a}"
                                  for (s, i), a in sorted(answers.items()))
                      + f"; {sum(len(v) for v in said.values())} replies kept")
        except Exception as exc:  # report every refusal, in the package's words
            print(f"{f.name}: REFUSED: {type(exc).__name__}: {exc}")
            bad += 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2:]))
