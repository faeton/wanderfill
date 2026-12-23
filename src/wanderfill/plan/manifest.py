"""The one form in which a list is hashed, saved, loaded and shown to the owner.

An answer is bound to the hash of the list it answers, so there is one spelling of every
value, and one reading of it: what does not fit is refused, never guessed at. The checks
raise ``ValueError`` saying what is wrong, for the caller to say where; the file readers
raise :class:`PlanInvalid`.
"""

from __future__ import annotations

import datetime as dt
import hashlib
import json
import math
import re
from collections.abc import Mapping, Sequence
from importlib.resources import files
from pathlib import Path
from typing import Any

from ..api.errors import PlanInvalid
from .model import _r, parse_when

_ESCAPES = {ord(c): f"\\u{ord(c):04x}" for c in "<>&\u2028\u2029"}


def canonical(value: object) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
                      allow_nan=False)


def sha256_of(value: object) -> str:
    """The hash of a value's canonical JSON."""
    return hashlib.sha256(canonical(value).encode("utf-8")).hexdigest()


def escape_data(value: object) -> str:
    """Canonical JSON to put in a script element of a page.

    The five characters occur only inside strings of it, so escaping them changes no value,
    and nothing in a name can end the element it is in.
    """
    return canonical(value).translate(_ESCAPES)


def fields(row: object, wanted: Sequence[str], what: str, optional: Sequence[str] = ()) -> None:
    if not isinstance(row, Mapping):
        raise ValueError(f"{what} must be an object, not {_r(row)}")
    for name in wanted:
        if name not in row:
            raise ValueError(f"{what} has no {name!r}")
    for name in row:
        if name not in wanted and name not in optional:
            raise ValueError(f"{what} has a field {_r(name)}, which this version does not know")


def whole(value: object, what: str, *, low: int | None = None) -> int:
    # Within what JavaScript counts exactly: the page reads ids and writes them back.
    if type(value) is not int or abs(value) >= 2**53 or (low is not None and value < low):
        least = "" if low is None else f" of {low} or more"
        raise ValueError(f"{what} must be a whole number{least}, not {_r(value)}")
    return value


def number(value: object, what: str, *, low: float = 0.0, high: float = math.inf) -> float:
    if type(value) in (int, float):
        try:
            number = float(value)
        except OverflowError:
            number = math.inf
        if math.isfinite(number) and low <= number <= high:
            return number + 0.0
    raise ValueError(f"{what} must be a number from {low:g} to {high:g}, not {_r(value)}")


def text(value: object, what: str) -> str:
    """``value`` with what UTF-8 cannot hold replaced: half a surrogate pair is no reason
    to refuse a list, and would be one to the file and to the hash."""
    if not isinstance(value, str):
        raise ValueError(f"{what} must be text, not {_r(value)}")
    return value.encode("utf-16", "surrogatepass").decode("utf-16", "replace")


def date(value: object, what: str) -> str:
    if isinstance(value, dt.date) and not isinstance(value, dt.datetime):
        return value.isoformat()
    try:
        day = parse_when(value)
    except ValueError as exc:
        raise ValueError(f"{what}: {exc}") from None
    if not isinstance(day, dt.date):
        raise ValueError(f"{what}: {_r(value)} is not YYYY-MM-DD")
    return day.isoformat()


def read_json(path: str | Path, what: str) -> Any:
    return json_of(read_bytes(path, what), path, what)


def read_bytes(path: str | Path, what: str, *, limit: int | None = None) -> bytes:
    try:
        with Path(path).open("rb") as f:
            data = f.read() if limit is None else f.read(limit + 1)
    except OSError as exc:
        raise PlanInvalid(f"{path}: cannot be read ({exc.strerror or exc})") from None
    if limit is not None and len(data) > limit:
        raise PlanInvalid(f"{path}: over {limit // 1_000_000} MB, which is no {what}")
    return data


def json_of(data: bytes, path: str | Path, what: str) -> Any:
    def no_number(text: str) -> None:
        raise ValueError(f"{text} is not a number")

    try:
        return json.loads(data.decode("utf-8"), object_pairs_hook=no_repeats,
                          parse_constant=no_number)
    except (ValueError, RecursionError) as exc:  # not JSON, not UTF-8, nested without end
        raise PlanInvalid(f"{path}: not a readable {what} ({exc})") from None


def no_repeats(pairs: list[tuple[str, Any]]) -> dict:
    out: dict[str, Any] = {}
    for key, value in pairs:
        if key in out:  # json keeps the last, and the owner may have read the first
            raise ValueError(f"an object gives {_r(key)} twice")
        out[key] = value
    return out


class Stored:
    """What a list that is hashed, saved, shown and answered has, whatever is in it.

    The trips list and the series list both have it. A class that takes it has ``created``
    and ``_content()``: the content is what is hashed, and ``created`` is kept beside it,
    unhashed, so that a list rebuilt with nothing changed is the same list.
    """

    account: int
    created: str

    def _content(self) -> dict:
        raise NotImplementedError

    @property
    def sha256(self) -> str:
        return sha256_of(self._content())

    def _stored(self) -> dict:
        """The file, and the page's data: the content, and what is not hashed beside it."""
        return {"sha256": self.sha256, "created": self.created, **self._content()}

    def to_json(self) -> str:
        return json.dumps(self._stored(), indent=1, ensure_ascii=False, allow_nan=False)

    def save(self, path: str | Path) -> Path:
        p = Path(path)
        p.write_text(self.to_json(), encoding="utf-8")
        return p


PAGE_DATA = "__DATA__"


def fill_page(template: str, data: object) -> str:
    """The page ``template`` of this package with ``data`` in it, by :func:`escape_data`.

    The template has the marker exactly once, or it is another template.
    """
    text = files(__package__).joinpath(template).read_text(encoding="utf-8")
    before, after = text.split(PAGE_DATA)
    return before + escape_data(data) + after


# What a page puts in the file it gives out, beside the answers: when it was saved, and how
# many of the list's questions it answers. Together or not at all; a file written in a
# conversation has none, and one changed by `answer` loses them (`trip_ask._update`).
SAVED = ("saved_at", "answered", "of")
# The page's own spelling of the time: UTC, to the second, as `datetime.isoformat` has it.
_SAVED_AT = re.compile(r"[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])"
                       r"T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]\+00:00")


def check_saved(raw: Mapping, answered: int, of: int) -> None:
    """The page's ``saved_at``, ``answered`` and ``of``, if the file has them: or
    :class:`ValueError`. ``answered`` and ``of`` are what the file answers and what the list
    asks, so the counts the file carries are true of it.
    """
    given = [name for name in SAVED if name in raw]
    if not given:
        return
    if len(given) != len(SAVED):
        raise ValueError("saved_at, answered and of come together, and this file has only "
                         + ", ".join(given))
    at = raw["saved_at"]
    if not isinstance(at, str) or not _SAVED_AT.fullmatch(at):
        raise ValueError("saved_at must be a time as the page writes it, such as "
                         f"2026-01-01T00:00:00+00:00, not {_r(at)}")
    if type(raw["answered"]) is not int or raw["answered"] != answered:
        raise ValueError(f"answered says {_r(raw['answered'])}, and {answered} are answered in "
                         "it: it was changed after the page saved it")
    if type(raw["of"]) is not int or raw["of"] != of:
        raise ValueError(f"of says {_r(raw['of'])}, and this list asks {of}: it was changed "
                         "after the page saved it")


def saved_of(path: str | Path, sha256: str, *, limit: int) -> tuple[str, int, int] | None:
    """``(saved_at, answered, of)`` of the answers file whose bytes have ``sha256``, as a
    reader has checked them, or ``None`` where it has none. Read again only to be said: a
    file that is not those bytes now is refused, and nothing is guessed of it.
    """
    data = read_bytes(path, "answers file", limit=limit)
    if hashlib.sha256(data).hexdigest() != sha256:
        raise PlanInvalid(f"{path} changed while it was read; run it again")
    raw = json_of(data, path, "answers file")
    if not isinstance(raw, Mapping) or "saved_at" not in raw:
        return None
    return raw["saved_at"], raw["answered"], raw["of"]


def check_answers_header(
    raw: object, body: Sequence[str], listed: Stored, *, answers_format: int
) -> None:
    """The fields every answers file has, of whichever list: or :class:`ValueError`.

    ``body`` are the fields of its own kind; ``via`` and ``said`` may be there too. The
    file is in the format this reads, for the account of ``listed``, and to ``listed`` by
    its hash, which is taken last: a whole list is hashed for it.
    """
    fields(raw, ("format", "account", "manifest", *body), "the answers file",
           ("via", "said", *SAVED))
    if type(raw["format"]) is not int or raw["format"] != answers_format:
        raise ValueError(f"format {_r(raw['format'])} is not {answers_format}, "
                         "the one this reads")
    if type(raw["account"]) is not int or raw["account"] != listed.account:
        raise ValueError(f"these are answers for account {_r(raw['account'])}, and the list "
                         f"is for account {listed.account}")
    if raw["manifest"] != listed.sha256:
        raise ValueError("these are answers to another list than this one; open the page that "
                         "was made with this list, and answer that")
