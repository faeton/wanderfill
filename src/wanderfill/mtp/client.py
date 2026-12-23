"""Talking to mtp.travel.

The site is a Next.js app with a backend-for-frontend under ``/bff/``. Auth is a
better-auth session cookie, ``__Secure-better-auth.session_token``; the
``csrf_token`` cookie the browser also sends is not needed. Reads are plain GETs
that answer JSON; writes are a POST or a DELETE on
``/bff/userChecklists/locations?id=..&type=..`` with no body.

There are no dates and no qualities on MTP: every list is a set of ids. So the
only write this client makes is *check*, and the one way to take something off is
:meth:`Mtp.uncheck_one`, which refuses everything but a single id in a list with
no cascade. Unchecking a UN country on MTP also unchecks every MTP location in it
(the site warns "Will uncheck sublocations"), which is exactly the kind of silent
mass deletion this package exists to prevent.

The session cookie is a credential. It travels in one header, is never logged,
and no request follows a redirect, so it cannot be handed to another host.
"""

from __future__ import annotations

import json
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from typing import Any

from ..api.errors import AuthError, TransportError, UnknownWriteOutcome, UnreadableAnswer
from ..api.transport import USER_AGENT, RateLimiter, Traffic, _inflate, _open

BASE = "https://mtp.travel"
BFF = BASE + "/bff"
COOKIE = "__Secure-better-auth.session_token"

# Every list ``/bff/userChecklists`` answers with, and what the profile calls it.
LISTS: dict[str, str] = {
    "locations": "MTP Regions",
    "uncountries": "UN Countries",
    "tccs": "TCC Regions",
    "unps": "ISO Regions",
    "capitalCities": "Capital Cities",
    "whss": "World Heritage Sites",
    "ichs": "Intangible Cultural Sites",
    "festivals": "Festivals",
    "trekkings": "Trekkings",
    "hotels": "Hotels",
    "bars": "The Best Bars",
    "restaurants": "The Best Restaurants",
    "beaches": "Beaches",
    "divesites": "The Best Dive Sites",
    "golfcourses": "Golf courses",
}

# The lists a check here can change. An answer without one of them is not read as an empty
# list: everything on it would be planned, and sent, again.
PLACE_LISTS = ("locations", "uncountries", "tccs", "unps", "capitalCities", "whss")

# Lists whose uncheck the site cascades into other lists. Never unchecked here.
CASCADING = frozenset({"uncountries", "tccs", "unps", "whss"})

# A batch the site itself sends is one click: one id, or a country's few. A sync of
# hundreds goes as many small requests at human pace, so a failure is narrow.
MAX_BATCH = 10


def _shown_ids(ids: list[int]) -> str:
    return ",".join(str(i) for i in ids)


@dataclass
class Mtp:
    """A signed-in MTP session. ``session`` is the cookie's value, URL-encoded as stored."""

    session: str
    timeout: float = 40.0
    retries: int = 3
    limiter: RateLimiter = field(default_factory=lambda: RateLimiter(1.5))
    read_limiter: RateLimiter = field(default_factory=lambda: RateLimiter(0.2))
    traffic: Traffic = field(default_factory=Traffic)

    def __post_init__(self) -> None:
        if not self.session or len(self.session) < 16:
            raise AuthError("no usable MTP session; set MTP_SESSION")

    def __repr__(self) -> str:  # pragma: no cover - cosmetic
        return "Mtp(session=<redacted>)"

    # -- plumbing ------------------------------------------------------------

    def _scrub(self, text: object) -> str:
        """An error's text without the session, which a proxy may echo back in it."""
        out = str(text)
        for s in {self.session, urllib.parse.unquote(self.session)}:
            out = out.replace(s, "<session>")
        return out

    def _headers(self, auth: bool) -> dict[str, str]:
        h = {"User-Agent": USER_AGENT, "Accept": "application/json", "Accept-Encoding": "gzip"}
        if auth:
            h["Cookie"] = f"{COOKIE}={self.session}"
        return h

    def _request(self, method: str, path: str, *, auth: bool = True) -> Any:
        """One call. Reads retry; writes get exactly one attempt (see api/transport)."""
        url = BFF + path
        write = method != "GET"
        req = urllib.request.Request(url, method=method, headers=self._headers(auth))
        attempts = 1 if write else self.retries + 1
        last: Exception | None = None
        for attempt in range(attempts):
            (self.limiter if write else self.read_limiter).wait()
            started = time.monotonic()
            try:
                with _open(req, timeout=self.timeout) as resp:
                    raw = _inflate(resp.read())
                self.traffic.add(f"{method} {path.split('?')[0]}", len(raw),
                                 time.monotonic() - started)
                try:
                    return json.loads(raw)
                except ValueError:
                    if write:
                        raise UnknownWriteOutcome(
                            f"{method} {path} answered {len(raw)} bytes that are not JSON. "
                            "Whether MTP applied it is unknown; read the lists back."
                        ) from None
                    raise UnreadableAnswer(f"{path}: the answer is not JSON") from None
            except urllib.error.HTTPError as exc:
                if exc.code in (401, 403):
                    raise AuthError(
                        f"MTP rejected the session ({exc.code}); sign in again") from exc
                if write and 300 <= exc.code < 400:
                    raise UnknownWriteOutcome(
                        f"{method} {path} answered a redirect ({exc.code}), not followed. Whether "
                        "MTP applied it is unknown; read the lists back.") from None
                if 300 <= exc.code < 400:
                    raise TransportError(f"{path} answered a redirect ({exc.code}); not followed, "
                                         "because the request carries the session") from None
                if write and 400 <= exc.code < 500 and exc.code != 408:
                    body = self._scrub(exc.read().decode("utf-8", "replace"))[:300]
                    raise TransportError(f"{method} {path} refused: {exc.code} {body}") from None
                last = exc
            except (UnknownWriteOutcome, UnreadableAnswer):
                raise
            except Exception as exc:
                last = exc
            if attempt < attempts - 1:
                time.sleep(1.5 * (attempt + 1))
        if write:
            raise UnknownWriteOutcome(
                f"{method} {path} sent, no usable answer ({self._scrub(last)}). "
                "Whether MTP applied it is unknown; do not retry blind. Read the lists back first."
            )
        raise TransportError(f"{path} failed after {attempts} attempts: {self._scrub(last)}")

    # -- reads -----------------------------------------------------------------

    def whoami(self) -> dict:
        """``{"user_id", "name", "expires"}`` for the session, or AuthError."""
        d = self._request("GET", "/auth/get-session")
        if not isinstance(d, dict) or not d.get("user"):
            raise AuthError("MTP has no session for this cookie; sign in again")
        u, s = d["user"], d.get("session") or {}
        name = " ".join(x for x in (u.get("firstName"), u.get("lastName")) if x)
        return {"user_id": int(u["id"]), "name": name, "expires": s.get("expiresAt")}

    def checklists(self, user_id: int | None = None) -> dict[str, list[int]]:
        """Every list and its checked ids: the whole of the profile's state.

        Strict: a list missing from the answer, or an id that is not a number, raises,
        because a plan or a verification built on half an answer is wrong quietly.
        """
        path = "/userChecklists" + (f"?user_id={int(user_id)}" if user_id else "")
        d = self._request("GET", path)
        data = d.get("data") if isinstance(d, dict) else None
        if not isinstance(data, dict):
            raise UnreadableAnswer(f"{path}: no lists in the answer")
        if gone := [k for k in PLACE_LISTS if not isinstance(data.get(k), list)]:
            raise UnreadableAnswer(f"{path}: the answer has no {', '.join(gone)} list")
        try:
            return {k: sorted(int(i) for i in v) for k, v in data.items() if isinstance(v, list)}
        except (TypeError, ValueError):
            raise UnreadableAnswer(f"{path}: a list holds something that is not an id") from None

    def catalogue(self, code: str) -> dict[int, dict]:
        """One list's catalogue, by id. Public; no session needed."""
        d = self._request("GET", f"/checklists/{urllib.parse.quote(code)}", auth=False)
        data = d.get("data") if isinstance(d, dict) else None
        if not isinstance(data, dict) or not data:
            raise UnreadableAnswer(f"checklists/{code}: empty catalogue")
        return {int(k): v for k, v in data.items()}

    # -- writes ----------------------------------------------------------------

    def check(self, kind: str, ids: list[int]) -> Any:
        """Mark ids as visited in one list. One request; never retried.

        Returns what MTP answered, which must be its ``checkIn`` of these ids; anything else
        is an unknown outcome. It proves nothing: callers read the lists back.
        """
        if kind not in LISTS:
            raise ValueError(f"unknown MTP list {kind!r}")
        ids = [int(i) for i in ids]
        if not ids or len(ids) > MAX_BATCH:
            raise ValueError(f"check takes 1..{MAX_BATCH} ids, not {len(ids)}")
        q = urllib.parse.urlencode({"id": _shown_ids(ids), "type": kind})
        answer = self._request("POST", f"/userChecklists/locations?{q}")
        data = answer.get("data") if isinstance(answer, dict) else None
        said = data.get("ids") if isinstance(data, dict) else None
        if not (isinstance(said, list) and data.get("method") == "checkIn"
                and data.get("type") == kind and {str(i) for i in ids} <= {str(i) for i in said}):
            raise UnknownWriteOutcome(
                f"the answer to checking {kind} {_shown_ids(ids)} is not a check-in of it. "
                "Whether MTP applied it is unknown; read the lists back.")
        return answer

    def uncheck_one(self, kind: str, item: int) -> Any:
        """Take ONE id off one list that does not cascade. The caller owns the confirmation."""
        if kind in CASCADING:
            raise ValueError(f"unchecking from {kind} cascades on MTP; refused")
        if kind not in LISTS:
            raise ValueError(f"unknown MTP list {kind!r}")
        q = urllib.parse.urlencode({"id": int(item), "type": kind})
        return self._request("DELETE", f"/userChecklists/locations?{q}")
