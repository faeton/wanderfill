"""The wanderfill marker in a profile's bio: one HTML comment, and an optional public line.

The bio is HTML the owner writes on ``/settings/``. This module owns one comment at its
end, and the one ``<p>`` line right after it when the owner asks for one; it never touches
the text around them:

    <!-- wanderfill {"_line":"🌍","cli@m5x":"2026-12-07T12:00Z"} -->
    <p>🌍</p>

The JSON is the **marker**: state that has to follow the owner between devices (which
one did what, and when), for the apps and the command line to read from one another.
``_line`` is reserved: it is the exact text of the public line, so the line is found again
by what it says and no closing comment is needed. With no line there is only the comment.

Measured on 2026-12-07:

- ``user/get-settings`` returns the bio byte for byte, comments and 4-byte emoji included,
  and the site's own editor (TinyMCE) keeps the comments when the owner saves the form.
- ``profile/get-profile-data``, which the public profile page draws, strips the tags and
  the comments. The page shows emoji as images, prints a link's text and a bare URL as
  plain text, and runs the paragraphs together.

So the marker is private from the public, and readable by anything holding the token: put
sync state in it (a date, a device, a hash), never a credential.

Pure: no network. ``api/client.save_bio`` sends what :func:`render` builds.
"""

from __future__ import annotations

import html
import json
import re
from dataclasses import dataclass, field

from .api.errors import WanderfillError

OPEN = "<!-- wanderfill {"
LINE_KEY = "_line"
_MARKER = re.compile(r"\n?<!-- wanderfill (?P<data>\{[^>]*?\}) -->")

# The status line and comment written by hand on 2026-12-07, before this module existed.
# They are wanderfill's own, so a save removes them. Only this exact text is recognised;
# anything else that mentions wanderfill is the owner's.
LEGACY = (
    "\n<p>Profile maintained with wanderfill &middot; last sync 2026-12-07</p>"
    "\n<!-- wanderfill: last sync 2026-12-07 -->"
)

MAX_DATA = 2000  # characters of encoded JSON; the bio is one text field, not storage
MAX_LINE = 300


class BioError(WanderfillError, ValueError):
    """The bio cannot be read or changed safely as it stands."""


@dataclass
class Block:
    """What the marker says: the public line (plain text, or None) and the private data."""

    line: str | None = None
    data: dict[str, str] = field(default_factory=dict)


def _encode(data: dict[str, str]) -> str:
    """JSON that cannot end an HTML comment: ``--``, ``<`` and ``>`` as \\u escapes.

    ``-->`` would close the comment early and ``--`` is not allowed inside one. JSON reads
    the escapes back as the same characters, so :func:`parse` needs no other decoding.
    Emoji and other non-ASCII stay as they are: the server stores them (2026-12-07).
    """
    text = json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    # Only a dash next to another one: a date keeps its dashes and stays readable.
    text = re.sub(r"-(?=-)|(?<=-)-", r"\\u002d", text)
    text = text.replace("<", "\\u003c").replace(">", "\\u003e")
    if len(text) > MAX_DATA:
        raise BioError(f"the marker would be {len(text)} characters; the limit is {MAX_DATA}")
    return text


def _line_html(line: str) -> str:
    return f"\n<p>{html.escape(line, quote=False)}</p>"


def parse(bio: str) -> tuple[Block | None, bool]:
    """The marker in ``bio``, or None, and whether the 2026-12-07 hand-written line is in it.

    Refuses a bio with more than one marker: guessing which is ours would edit the owner's
    text. A public line the owner deleted on the site is taken as gone, not as an error.
    """
    bio = bio or ""
    found = list(_MARKER.finditer(bio))
    if bio.count(OPEN) != len(found) or len(found) > 1:
        raise BioError(
            f"the bio has {bio.count(OPEN)} wanderfill markers, {len(found)} of them readable; "
            "expected none or one. Fix it on nomadmania.com/settings/ (source view) first."
        )
    legacy = LEGACY in bio
    if not found:
        return None, legacy
    try:
        data = json.loads(found[0].group("data"))
    except ValueError:
        raise BioError("the wanderfill marker in the bio is not JSON") from None
    if not isinstance(data, dict) or not all(
        isinstance(k, str) and isinstance(v, str) for k, v in data.items()
    ):
        raise BioError("the wanderfill marker is not a map of strings to strings")
    line = data.pop(LINE_KEY, None)
    if line is not None and not bio.startswith(_line_html(line), found[0].end()):
        line = None  # the owner took it out
    return Block(line, data), legacy


def render(bio: str, block: Block | None) -> str:
    """``bio`` with the marker (and its line) replaced, added at the end, or removed.

    The owner's text is not changed, other than the 2026-12-07 hand-written line, which goes
    whenever a marker is written or removed. The line is escaped: it is text, not HTML.
    """
    bio = bio or ""
    old, _ = parse(bio)
    rest = bio
    m = _MARKER.search(bio)
    if m:
        end = m.end()
        if old is not None and old.line is not None:
            end += len(_line_html(old.line))
        rest = bio[: m.start()] + bio[end:]
    rest = rest.replace(LEGACY, "")
    if block is None:
        return rest
    if LINE_KEY in block.data:
        raise BioError(f"{LINE_KEY!r} is the public line's key; set it with --line")
    data = dict(block.data)
    if block.line is not None:
        if "\n" in block.line or not block.line.strip():
            raise BioError("the public line must be one non-empty line")
        if len(block.line) > MAX_LINE:
            raise BioError(f"the public line is longer than {MAX_LINE} characters")
        data[LINE_KEY] = block.line
    out = rest + f"\n<!-- wanderfill {_encode(data)} -->"
    if block.line is not None:
        out += _line_html(block.line)
    return out


def public_text(bio: str) -> str:
    """Roughly what the public page shows: the bio with comments and tags taken out.

    For a preview only. The server's own stripping is what counts, and
    ``profile/get-profile-data`` is where to read it.
    """
    text = re.sub(r"<!--.*?-->", "", bio or "", flags=re.S)
    text = re.sub(r"<[^>]+>", "", text)
    return html.unescape(text).strip()


def png_size(png: bytes) -> tuple[int, int]:
    """Width and height from a PNG's IHDR chunk; refuses anything that is not a PNG."""
    if png[:8] != b"\x89PNG\r\n\x1a\n" or png[12:16] != b"IHDR" or len(png) < 24:
        raise BioError("the avatar original is not a PNG")
    return int.from_bytes(png[16:20], "big"), int.from_bytes(png[20:24], "big")
