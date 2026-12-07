"""Check the Swift package's module graph against docs/swift-rebuild.md section 4.2 (R2).

The authority boundaries are the graph: the planner cannot reach a write, the executor
cannot reach the review or grading code, and only the CLI links the undo coordinators. This
reads `swift package describe --type json` and fails if any target's transitive
dependencies reach a module they must not, or if a product carries a module it must not.

Read-only; run from swift/:  python3 Tools/check-graph.py
"""

from __future__ import annotations

import json
import subprocess
import sys

# target -> modules it must never reach, directly or transitively
FORBIDDEN = {
    "WanderModel": {"WanderGeo", "WanderReview", "WanderRead", "WanderPlan", "WanderWrite",
                    "WanderUndo"},
    "WanderGeo": {"WanderReview", "WanderRead", "WanderPlan", "WanderWrite", "WanderUndo"},
    "WanderReview": {"WanderRead", "WanderPlan", "WanderWrite", "WanderUndo"},
    "WanderRead": {"WanderPlan", "WanderWrite", "WanderUndo"},
    # The planner reads and never writes.
    "WanderPlan": {"WanderWrite", "WanderUndo"},
    # The executor computes nothing.
    "WanderWrite": {"WanderGeo", "WanderReview", "WanderPlan", "WanderUndo"},
    "WanderUndo": {"WanderGeo", "WanderReview", "WanderPlan"},
}
# product -> modules it must not contain
PRODUCTS = {
    "WanderReadKit": {"WanderWrite", "WanderUndo"},
    "WanderWriteKit": {"WanderUndo", "WanderPlan", "WanderReview", "WanderGeo"},
}


def main() -> int:
    raw = subprocess.run(["swift", "package", "describe", "--type", "json"],
                         check=True, capture_output=True, text=True).stdout
    pkg = json.loads(raw[raw.index("{"):])
    deps = {t["name"]: set(t.get("target_dependencies", [])) for t in pkg["targets"]}

    def reach(name: str, seen: set[str] | None = None) -> set[str]:
        seen = set() if seen is None else seen
        for d in deps.get(name, ()):
            if d not in seen:
                seen.add(d)
                reach(d, seen)
        return seen

    problems = []
    for target, banned in FORBIDDEN.items():
        if target not in deps:
            problems.append(f"{target}: not in the package")
            continue
        bad = reach(target) & banned
        if bad:
            problems.append(f"{target} reaches {sorted(bad)}")
    for product in pkg["products"]:
        name = product["name"]
        if name in PRODUCTS:
            carried = set(product["targets"])
            for t in product["targets"]:
                carried |= reach(t)
            bad = carried & PRODUCTS[name]
            if bad:
                problems.append(f"product {name} carries {sorted(bad)}")
    for p in problems:
        print("graph:", p, file=sys.stderr)
    if not problems:
        print(f"graph: {len(FORBIDDEN)} targets and {len(PRODUCTS)} products as section 4.2 says")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
