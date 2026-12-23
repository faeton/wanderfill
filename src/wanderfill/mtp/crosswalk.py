"""From NomadMania regions to MTP regions, by their polygons and never by their names.

The two sites cut the world differently: about 1,380 NomadMania regions against
1,500 MTP ones, split along different lines. A region marked on NomadMania is the
owner's claim to have been *somewhere in it*. That carries over to MTP only when
the NomadMania region lies inside one MTP region, so that anywhere in it is in
that MTP region too. Then the MTP region follows, with no guess in between.

When a NomadMania region straddles two or more MTP regions, being in it does not
say which. Picking the biggest share, or all of them, is the interpolation rule 1
of ``AGENTS.md`` forbids. Those regions come back as ``split`` with their shares,
and only coordinates the owner was at (their photos, :class:`MtpResolver`) or the
owner's own answer can settle them.

Polygons come from tiles, simplified with zoom, so borders disagree by a few
hundred metres even where the two sites meant the same line. ``INSIDE`` allows for
that; it is a tolerance for drawing, not a probability of having been there.
"""

from __future__ import annotations

import math
from collections.abc import Iterable
from dataclasses import dataclass, field

# Shares are of the part of a NomadMania region that lies under any MTP polygon of the
# layer, not of the whole region: NomadMania draws coastal regions with their sea, and
# MTP draws land, so Crete is 71% Greece by whole area and 100% Greece by land.
# The sea is nobody's region on MTP, so it says nothing about which one was visited.
#
# Share of that covered area which must fall in one MTP polygon for it to follow.
# Measured on z7 tiles: a border both sites draw costs up to about 2%, rarely more.
INSIDE = 0.97
# Shares below this are border noise and are not listed as candidates.
SLIVER = 0.02
# Under this much of a region's own area covered by the layer, the overlap is a
# coastline brushing a sea region, and the region is unmatched.
MIN_COVER = 0.02


@dataclass
class Link:
    nm_region: int
    nm_name: str
    status: str  # "inside", "split", "unmatched" (no MTP polygon under it)
    shares: list[tuple[int, float]] = field(default_factory=list)  # (mtp id, share), largest first
    covered: float = 0.0  # share of the region's whole area under the layer's polygons

    @property
    def mtp(self) -> int | None:
        """The MTP region that follows, for ``inside`` only."""
        return self.shares[0][0] if self.status == "inside" else None


def _area(geom) -> float:
    """Area scaled by cos(latitude) of the centroid: near enough to equal-area for shares."""
    if geom.is_empty:
        return 0.0
    return geom.area * math.cos(math.radians(geom.centroid.y))


def crosswalk(nm: Iterable[tuple[int, str, object]],
              mtp: Iterable[tuple[int, object]]) -> dict[int, Link]:
    """For each NomadMania region ``(id, name, geometry)``, how it lies over MTP's.

    Geometries are shapely, in lon/lat degrees.
    """
    from shapely.strtree import STRtree

    mtp = [(i, g) for i, g in mtp if not g.is_empty]
    tree = STRtree([g for _, g in mtp])
    out: dict[int, Link] = {}
    for rid, name, g in nm:
        total = _area(g)
        if total <= 0:
            out[rid] = Link(rid, name, "unmatched")
            continue
        raw: list[tuple[int, float]] = []
        for k in tree.query(g):
            mid, mg = mtp[int(k)]
            a = _area(g.intersection(mg))
            if a > 0:
                raw.append((mid, a))
        covered = sum(a for _, a in raw)
        cover = covered / total
        if cover < MIN_COVER:
            out[rid] = Link(rid, name, "unmatched", [], round(cover, 4))
            continue
        shares = sorted(((mid, round(a / covered, 4)) for mid, a in raw if a / covered >= SLIVER),
                        key=lambda t: -t[1])
        status = "inside" if shares and shares[0][1] >= INSIDE else "split"
        out[rid] = Link(rid, name, status, shares, round(cover, 4))
    return out


def implied(
    links: dict[int, Link], visited: Iterable[int]
) -> tuple[dict[int, list[int]], list[Link]]:
    """What the visited NomadMania regions imply on MTP.

    Returns ``({mtp id: [nm regions that imply it]}, [links that do not settle it])``.
    The second list is split, unmatched or unknown regions: questions, not answers.
    """
    follows: dict[int, list[int]] = {}
    open_: list[Link] = []
    for rid in visited:
        link = links.get(int(rid))
        if link is None:
            open_.append(Link(int(rid), "", "unmatched"))
        elif link.mtp is not None:
            follows.setdefault(link.mtp, []).append(int(rid))
        else:
            open_.append(link)
    return follows, open_
