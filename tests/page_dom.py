"""Running a rendered page's own scripts in node, with ``trips_page_dom.js`` or
``review_page_dom.js``. ``test_trips.py`` and ``test_review.py`` call it from their ``run``.

``HOOKS`` is where the conformance recorder listens: each is called with the page's kind
(``trips`` or ``review``), the list the page was rendered from, the body as written to its
file, and node's ``CompletedProcess``. It records the list and the body, so that the Swift
suite runs the same harness on the page Swift renders from that list.
"""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

NODE = shutil.which("node")
HARNESS = {"trips": "trips_page_dom.js", "review": "review_page_dom.js"}
HOOKS: list = []


def harness(kind: str) -> Path:
    return Path(__file__).with_name(HARNESS[kind])


def run_page(kind: str, tmp_path: Path, m, page: str, body: str) -> subprocess.CompletedProcess:
    """Node's run of ``body`` against ``page``, the page rendered from the list ``m``."""
    page_file, code = tmp_path / "page.html", tmp_path / "body.js"
    page_file.write_text(page, encoding="utf-8")
    code.write_text(body, encoding="utf-8")
    done = subprocess.run([NODE, str(harness(kind)), str(page_file), str(code)],
                          capture_output=True, encoding="utf-8", timeout=60, check=False)
    for hook in HOOKS:
        hook(kind, m, body, done)
    return done
