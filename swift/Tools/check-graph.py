"""Check the authority graph of docs/swift-rebuild.md section 4.2 (R2), from the package to
the apps.

The authority boundaries are the graph: the planner cannot reach a write, the executor
cannot reach the review or grading code, only the command line links the undo coordinators,
and a read-only app links the read kit and nothing else. Four checks:

1. **Targets.** `swift package describe --type json`: no target's transitive dependencies
   reach a module they must not.
2. **Products.** `WanderReadKit` carries no write or undo module, `WanderWriteKit` no
   planner or review code.
3. **Apps.** Every `project.yml` under `apple/` (xcodegen): a target that depends on this
   package names the product `WanderReadKit` and no other. Not `WanderWriteKit`, not
   `WanderUndoKit`, not the package with no product named. This is phase 2's exit
   criterion "neither app target links WanderWriteKit"; it is loosened for the phase 4
   targets by naming them in `MAY_WRITE`, in the commit that gives them a write.
4. **Write paths.** No source file of a module in `WanderReadKit` holds the path of a write
   (`add-visit`, `new-trip`, `my_series`, ...), in code or in a comment: what an app links
   cannot name one. With `--binary FILE...` the same strings are looked for in built
   binaries, which is the other half of that exit criterion and is run on the Mac against
   the built apps.

Read-only; run from swift/:

    python3 Tools/check-graph.py
    python3 Tools/check-graph.py --binary path/to/Wanderfill.app/Wanderfill
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

SWIFT = Path(__file__).resolve().parents[1]
ROOT = SWIFT.parent

# target -> modules it must never reach, directly or transitively
FORBIDDEN = {
    "WanderModel": {"WanderGeo", "WanderReview", "WanderRead", "WanderPlan", "WanderWrite",
                    "WanderUndo"},
    "WanderGeo": {"WanderReview", "WanderRead", "WanderPlan", "WanderWrite", "WanderUndo"},
    "WanderReview": {"WanderRead", "WanderPlan", "WanderWrite", "WanderUndo"},
    # The Mac's Photos database: a source, as the review code is.
    "WanderPhotosLibrary": {"WanderRead", "WanderPlan", "WanderWrite", "WanderUndo"},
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
# What an app may link of this package.
APP_PRODUCTS = {"WanderReadKit"}
# (project.yml relative to the repository, target) -> more products it may link. Empty
# until phase 4, when the iPhone and Mac apps get `WanderWriteKit`. Never `WanderUndoKit`.
MAY_WRITE: dict[tuple[str, str], set[str]] = {}
# The paths of every write `api/client.py` has. None may be named by what an app links.
WRITE_PATHS = (
    "add-visit", "update-visit", "new-trip", "update-trip", "delete-trip", "delete-visit",
    "set-not-visited", "updateMQP", "updateTCC", "set-kye", "my_series",
)


def package_graph() -> tuple[dict[str, set[str]], list[dict]]:
    raw = subprocess.run(["swift", "package", "describe", "--type", "json"], cwd=SWIFT,
                         check=True, capture_output=True, text=True).stdout
    pkg = json.loads(raw[raw.index("{"):])
    deps = {t["name"]: set(t.get("target_dependencies", [])) for t in pkg["targets"]}
    return deps, pkg["products"]


def reach(deps: dict[str, set[str]], name: str, seen: set[str] | None = None) -> set[str]:
    seen = set() if seen is None else seen
    for d in deps.get(name, ()):
        if d not in seen:
            seen.add(d)
            reach(deps, d, seen)
    return seen


def check_package(deps: dict[str, set[str]], products: list[dict]) -> list[str]:
    problems = []
    for target, banned in FORBIDDEN.items():
        if target not in deps:
            problems.append(f"{target}: not in the package")
            continue
        if bad := reach(deps, target) & banned:
            problems.append(f"{target} reaches {sorted(bad)}")
    for product in products:
        name = product["name"]
        if name in PRODUCTS:
            carried = set(product["targets"])
            for t in product["targets"]:
                carried |= reach(deps, t)
            if bad := carried & PRODUCTS[name]:
                problems.append(f"product {name} carries {sorted(bad)}")
    return problems


def _entries(lines: list[str], start: int, indent: int):
    """The lines of one block: those after ``start`` indented deeper than ``indent``."""
    for line in lines[start + 1:]:
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if len(line) - len(line.lstrip()) <= indent:
            return
        yield line


def _scalar(text: str) -> str:
    return text.split("#", 1)[0].strip().strip("'\"")


def project_links(path: Path) -> list[tuple[str, str | None]]:
    """``(target, product)`` for every dependency on this package in one xcodegen project.

    Not a YAML parser: it reads the two blocks it needs by indentation, which is how
    xcodegen's own examples and every project here are written. A project it cannot make
    sense of names no package and is reported by the caller.
    """
    lines = path.read_text(encoding="utf-8").splitlines()
    top = {line.split(":", 1)[0]: i for i, line in enumerate(lines)
           if line[:1].isalpha() and ":" in line}
    ours: set[str] = set()
    if "packages" in top:
        name = None
        for line in _entries(lines, top["packages"], 0):
            depth = len(line) - len(line.lstrip())
            key, _, value = line.strip().partition(":")
            if depth == 2:
                name = key
            elif key == "path" and name:
                where = (path.parent / _scalar(value)).resolve()
                if where == SWIFT:
                    ours.add(name)
    links: list[tuple[str, str | None]] = []
    if "targets" in top:
        target = None
        current: list | None = None  # [target, product] of the dependency being read
        for line in _entries(lines, top["targets"], 0):
            depth = len(line) - len(line.lstrip())
            text = line.strip()
            if depth == 2 and text.endswith(":"):
                target, current = text[:-1], None
                continue
            item = text.startswith("- ")
            key, _, value = text.removeprefix("- ").partition(":")
            if item:
                current = None
            if key == "package" and target and _scalar(value) in ours:
                current = [target, None]
                links.append(current)  # filled in below when a product line follows
            elif key == "product" and current is not None and not item:
                current[1] = _scalar(value)
    return [(t, p) for t, p in links]


def check_apps() -> tuple[list[str], int]:
    problems, seen = [], 0
    for project in sorted((ROOT / "apple").rglob("project.yml")):
        where = str(project.relative_to(ROOT))
        for target, product in project_links(project):
            seen += 1
            allowed = APP_PRODUCTS | MAY_WRITE.get((where, target), set())
            if product not in allowed:
                problems.append(
                    f"{where}: target {target} links {product or 'the package, no product named'}; "
                    f"an app links {', '.join(sorted(allowed))} only")
    return problems, seen


def read_kit_sources(deps: dict[str, set[str]], products: list[dict]) -> list[Path]:
    kit = next(p for p in products if p["name"] == "WanderReadKit")
    modules = set(kit["targets"])
    for t in kit["targets"]:
        modules |= reach(deps, t)
    return sorted(f for m in modules if (SWIFT / "Sources" / m).is_dir()
                  for f in (SWIFT / "Sources" / m).rglob("*.swift"))


def check_write_paths(files: list[Path]) -> list[str]:
    problems = []
    for f in files:
        data = f.read_bytes()
        for path in WRITE_PATHS:
            if path.encode() in data:
                problems.append(f"{f.relative_to(ROOT) if f.is_relative_to(ROOT) else f}: "
                                f"holds the write path {path!r}")
    return problems


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--binary", nargs="+", type=Path, metavar="FILE",
                    help="also look for the write paths in these built binaries")
    args = ap.parse_args()

    deps, products = package_graph()
    problems = check_package(deps, products)
    app_problems, links = check_apps()
    problems += app_problems
    sources = read_kit_sources(deps, products)
    problems += check_write_paths(sources)
    for binary in args.binary or []:
        if not binary.is_file():
            problems.append(f"{binary}: not a file")
        else:
            problems += check_write_paths([binary])
    for p in problems:
        print("graph:", p, file=sys.stderr)
    if not problems:
        print(f"graph: {len(FORBIDDEN)} targets and {len(PRODUCTS)} products as section 4.2 "
              f"says; {links} app target{'s' * (links != 1)} linking this package, "
              f"{', '.join(sorted(APP_PRODUCTS))} only; no write path in {len(sources)} "
              "source files of the read kit"
              + (f" or in {len(args.binary)} binar{'ies' if len(args.binary) != 1 else 'y'}"
                 if args.binary else ""))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
