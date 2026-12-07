"""Phase 0: does nomadmania.com redirect any API path today? (docs/swift-rebuild.md, 8.1)

What it sends, all reads, each once, no retry, no redirect followed:
  1. POST https://nomadmania.com/webapi/user/status-quick    with the NMTOKEN header
  2. POST http://nomadmania.com/webapi/user/status-quick     WITHOUT the token
  3. POST https://www.nomadmania.com/webapi/user/status-quick WITHOUT the token
  4. POST https://nomadmania.com/ajax/V2/  action=getData&type=seriesSingle&id=22&lang=en
     with the token form field
  5. GET  https://maps.nomadmania.travel/tiles/regions/4/9/5.pbf  (no auth)

2 and 3 go without the token on purpose: plain http would carry it in clear text, and
whether a URL form redirects is decided before any token is read.

What it prints: per request, the status code, and for a 3xx only the Location's scheme and
host. Never a body, never a header value other than that host, never the token. The token
is read by wanderfill's own `find_token` (NM_TOKEN, then .env), inside this process.

Run it yourself, from the repository, with the package's Python:
    .venv/bin/python apple/Spikes/Redirects/check_redirects.py
"""

from __future__ import annotations

import http.client
import sys
import urllib.parse

from wanderfill.cli.common import find_token

UA = "wanderfill/0.1 (+https://github.com/faeton/wanderfill)"


def send(method: str, url: str, body: dict | None, headers: dict) -> str:
    u = urllib.parse.urlsplit(url)
    cls = http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection
    conn = cls(u.hostname, timeout=30)
    data = urllib.parse.urlencode(body).encode() if body is not None else None
    h = {"User-Agent": UA, **headers}
    if data is not None:
        h["Content-Type"] = "application/x-www-form-urlencoded"
    try:
        conn.request(method, u.path or "/", body=data, headers=h)
        r = conn.getresponse()
        r.read()  # drained, never printed
        out = str(r.status)
        if 300 <= r.status < 400:
            loc = urllib.parse.urlsplit(r.getheader("Location") or "")
            where = f"{loc.scheme}://{loc.hostname}" if loc.hostname else "a relative path"
            out += f" -> {where}"
        return out
    except Exception as exc:  # what failed, not what was sent
        return f"no answer ({type(exc).__name__})"
    finally:
        conn.close()


def main() -> int:
    token, source = find_token()
    if not token:
        print("No token found (NM_TOKEN or .env). Nothing sent.")
        return 1
    print(f"token from: {source}")
    checks = [
        ("webapi https, token", "POST", "https://nomadmania.com/webapi/user/status-quick",
         {}, {"NMTOKEN": token, "LANG": "en", "platform": "web"}),
        ("webapi http, no token", "POST", "http://nomadmania.com/webapi/user/status-quick",
         {}, {}),
        ("webapi www, no token", "POST", "https://www.nomadmania.com/webapi/user/status-quick",
         {}, {}),
        ("ajax/V2 https, token", "POST", "https://nomadmania.com/ajax/V2/",
         {"action": "getData", "type": "seriesSingle", "id": "22", "lang": "en",
          "token": token}, {}),
        ("tile GET", "GET", "https://maps.nomadmania.travel/tiles/regions/4/9/5.pbf",
         None, {}),
    ]
    for label, method, url, body, headers in checks:
        print(f"{label:24} {send(method, url, body, headers)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
