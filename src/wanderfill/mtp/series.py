"""NomadMania series items to MTP list items, by name, exactly.

NomadMania's World Heritage Sites (series 22) and MTP's ``whss`` are both the
UNESCO list, 1273 sites; World Capitals (series 1) covers MTP's 193
``capitalCities`` and more. Neither side carries the other's id, and NomadMania
mostly lacks UNESCO numbers, so the join is the name.

Only an exact match after normalisation (accents, case, punctuation, articles,
parenthesised asides) to exactly one MTP item is accepted. A renamed or extended
site ("Ha Long Bay" against "Ha Long Bay - Cat Ba Archipelago") is reported with
its nearest names and left to the owner. Near enough is not a match.

MTP's ``whss`` list holds sites (``parent_id`` null) and their components. Only
sites are matched: checking a component makes the browser check its site too, and
a component is a narrower claim than NomadMania's tick.
"""

from __future__ import annotations

import difflib
import re
import unicodedata

_ARTICLES = re.compile(r"\b(the|of|and|de|du|la|le|des|del|di)\b")


def norm(name: str) -> str:
    s = "".join(ch for ch in unicodedata.normalize("NFKD", name or "")
                if not unicodedata.combining(ch)).lower()
    s = re.sub(r"<[^>]+>", " ", s).replace("&", " and ")
    s = re.sub(r"\(.*?\)", " ", s)
    s = re.sub(r"[\W_]+", " ", s)
    return " ".join(_ARTICLES.sub(" ", s).split())


def mtp_items(kind: str, catalogue: dict[int, dict]) -> dict[int, dict]:
    if kind == "whss":
        return {i: x for i, x in catalogue.items() if x.get("parent_id") is None}
    return dict(catalogue)


def match(nm_items: list[dict], mtp: dict[int, dict]) -> tuple[dict[int, int], list[dict]]:
    """``({nm item id: mtp id}, [unmatched nm items with their nearest MTP names])``."""
    by: dict[str, list[int]] = {}
    for i, x in mtp.items():
        by.setdefault(norm(x.get("title") or x.get("location_name") or ""), []).append(i)
    found: dict[int, int] = {}
    rest: list[dict] = []
    for it in nm_items:
        k = norm(it.get("name", ""))
        hits = by.get(k, []) if k else []  # no name left is no name to match by
        if len(hits) == 1:
            found[int(it["id"])] = hits[0]
        else:
            close = difflib.get_close_matches(k, list(by), n=3, cutoff=0.6)
            rest.append({"nm": int(it["id"]), "name": it.get("name"), "country": it.get("country"),
                         "nearest": [{"mtp": j, "title": mtp[j].get("title")}
                                     for c in close for j in by[c]]})
    return found, rest
