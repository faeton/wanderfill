"""MTP's region polygons, and coordinates resolved against them.

The site's map paints from one Mapbox vector tileset, ``cveley.main-map``. Its
tiles carry four polygon layers, each feature tagged with the id the checklists
use (``id``, or ``locid`` where ``id`` is absent):

    locations     MTP Regions (1500 in the catalogue)
    tccs          TCC Regions
    uncountries   UN Countries
    unps          ISO Regions

The tiles exist to zoom 10 and are about 1.2 GB in all. Most of the sea is a 404.
A handful of catalogue entries have no polygon at all (reefs, rocks, UN
Headquarters, the Order of Malta); a point never resolves to those.

Fetching uses the public Mapbox token MTP ships in its own JavaScript, read from
the site at run time and not kept in this repository; the tiles, like
NomadMania's, are fetched for the user's own use and cached in their directory.
"""

from __future__ import annotations

import gzip
import re
import urllib.error
import urllib.request
from collections.abc import Iterable, Iterator
from dataclasses import dataclass
from pathlib import Path

from ..geo.tiles import TileReader, deg2tile, neighbourhood, tile_bounds

TILESET = "cveley.main-map"
LAYERS = ("locations", "tccs", "uncountries", "unps")
SITE = "https://mtp.travel"
_TOKEN_RE = re.compile(rb"pk\.eyJ[A-Za-z0-9._-]{20,}")


def discover_token(timeout: float = 30.0) -> str:
    """The Mapbox token from MTP's own scripts, or "" if it cannot be found."""
    def get(url: str) -> bytes:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            data = r.read()
        return gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data

    try:
        html = get(SITE + "/")
    except Exception:
        return ""
    for src in dict.fromkeys(re.findall(rb'src="(/_next/static/chunks/[^"]+\.js)"', html)):
        try:
            m = _TOKEN_RE.search(get(SITE + src.decode()))
        except Exception:
            continue
        if m:
            return m.group(0).decode()
    return ""


class MtpTileReader(TileReader):
    """:class:`TileReader` over MTP's tileset. ``failed`` means the same thing there."""

    def __init__(self, cache_dir=None, token: str | None = None, **kw):
        default = Path.home() / ".cache" / "wanderfill" / "mtp-tiles"
        super().__init__(cache_dir=cache_dir or default, **kw)
        self._token = token
        self.token_file = self.cache / "mapbox-token"

    @property
    def token(self) -> str:
        if self._token is None:
            try:
                self._token = self.token_file.read_text().strip()
            except OSError:
                self._token = ""
            if not self._token:
                self._token = discover_token()
                if self._token:
                    self.token_file.write_text(self._token)
        return self._token

    def _fetch(self, layer: str, z: int, x: int, y: int) -> bytes | None:
        if not self.token:
            return None
        url = (f"https://api.mapbox.com/v4/{TILESET}/{z}/{x}/{y}.vector.pbf"
               f"?access_token={self.token}")
        req = urllib.request.Request(url, headers={"Referer": SITE + "/",
                                                   "User-Agent": "Mozilla/5.0"})
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as r:
                data = r.read()
            return gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data
        except urllib.error.HTTPError as exc:
            if exc.code == 401:  # the site rotated its token: find the new one next time
                self.token_file.unlink(missing_ok=True)
                self._token = None
                return None
            return b"" if exc.code in (204, 404, 410) else None
        except Exception:
            return None

    def features(self, z: int, x: int, y: int) -> list[tuple[str, int, dict, object]]:
        """(layer, id, properties, shapely geometry in degrees) for one tile, memoised.

        A failed tile is not memoised, so the next caller asks again.
        """
        key = ("main", z, x, y)
        hit = self._memo.get(key)
        if hit is not None:
            self._memo.move_to_end(key)
            return hit
        hit = list(self._features(z, x, y))
        if key not in self.failed:
            self._memo[key] = hit
            while len(self._memo) > self._memo_size:
                self._memo.popitem(last=False)
        return hit

    def _features(self, z: int, x: int, y: int) -> Iterator[tuple[str, int, dict, object]]:
        from shapely.affinity import affine_transform
        from shapely.geometry import shape

        tile = self.decode("main", z, x, y)
        west, south, east, north = tile_bounds(x, y, z)
        for name, lyr in tile.items():
            ext = lyr.get("extent", 4096)
            m = [(east - west) / ext, 0, 0, (north - south) / ext, west, south]
            for f in lyr.get("features", []):
                p = f.get("properties", {})
                ident = p.get("id", p.get("locid"))
                if ident is None:
                    continue
                g = shape(f["geometry"])
                if not g.is_valid:
                    g = g.buffer(0)
                yield name, int(ident), p, affine_transform(g, m)


@dataclass(frozen=True)
class MtpPlace:
    """Where one coordinate is on MTP's map. ``None`` in a layer: in no polygon of it."""

    lat: float
    lon: float
    location: int | None
    tcc: int | None
    uncountry: int | None
    iso: int | None
    method: str  # "interior", "nearest" (within tolerance), "unresolved", "tile_error"
    distance_deg: float = 0.0

    @property
    def confident(self) -> bool:
        return self.method == "interior"


class MtpResolver:
    """Coordinates to MTP ids, in the four layers at once.

    The same discipline as :class:`wanderfill.geo.resolve.RegionResolver`: inside a
    polygon is ``interior``; outside all of them but within ``tolerance_deg`` of one
    is ``nearest`` and says so; farther is ``unresolved`` (sea, flights); a tile
    that could not be read is ``tile_error`` and never "no region".
    """

    def __init__(self, reader: MtpTileReader | None = None, zoom: int = 10,
                 tolerance_deg: float = 0.05):
        self.reader = reader or MtpTileReader()
        self.zoom = zoom
        self.tolerance = tolerance_deg

    def resolve(self, lat: float, lon: float) -> MtpPlace:
        from shapely.geometry import Point

        pt = Point(lon, lat)
        x, y = deg2tile(lat, lon, self.zoom)
        hit: dict[str, int] = {}
        for name, ident, _p, g in self.reader.features(self.zoom, x, y):
            if name in LAYERS and name not in hit and g.covers(pt):
                hit[name] = ident
        if (("main", self.zoom, x, y)) in self.reader.failed:
            return MtpPlace(lat, lon, None, None, None, None, "tile_error")
        if "locations" in hit:
            return MtpPlace(lat, lon, hit.get("locations"), hit.get("tccs"),
                            hit.get("uncountries"), hit.get("unps"), "interior")
        best: dict[str, tuple[float, int]] = {}
        tiles = neighbourhood(lat, lon, self.zoom)
        for tx, ty in tiles:
            for name, ident, _p, g in self.reader.features(self.zoom, tx, ty):
                d = g.distance(pt)
                if d <= self.tolerance and (name not in best or d < best[name][0]):
                    best[name] = (d, ident)
        if any(("main", self.zoom, tx, ty) in self.reader.failed for tx, ty in tiles):
            return MtpPlace(lat, lon, None, None, None, None, "tile_error")
        if "locations" not in best:
            return MtpPlace(lat, lon, None, None, None, None, "unresolved")
        pick = {k: v[1] for k, v in best.items()}
        return MtpPlace(lat, lon, pick.get("locations"), pick.get("tccs"),
                        pick.get("uncountries"), pick.get("unps"), "nearest",
                        best["locations"][0])

    def resolve_many(self, points: Iterable[tuple[float, float]]) -> list[MtpPlace]:
        """In tile order, so the reader's memo holds; answers in the order asked."""
        pts = list(points)
        order = sorted(range(len(pts)), key=lambda i: deg2tile(*pts[i], self.zoom))
        out: list[MtpPlace | None] = [None] * len(pts)
        for i in order:
            out[i] = self.resolve(*pts[i])
        return out  # type: ignore[return-value]


def harvest(raw, zoom: int, workers: int = 4, progress=None) -> list[tuple[int, int]]:
    """Every tile present at ``zoom``, found by walking down from z0.

    ``raw(z, x, y)`` returns a tile's bytes (empty for none). The children of an
    absent tile are not asked for: where z-1 has no tile, z has none either, which
    turns 16,384 requests at z7 into about 9,000. A tile that failed reads as absent
    here, so the caller must look at its reader's ``failed`` and refuse to build
    anything from a walk with one.
    """
    import concurrent.futures as cf

    level = [(0, 0)]
    for z in range(zoom + 1):
        with cf.ThreadPoolExecutor(workers) as ex:
            sizes = list(ex.map(lambda xy, z=z: (xy, len(raw(z, *xy))), level))
        present = [xy for xy, n in sizes if n]
        if progress:
            progress(z, len(level), len(present))
        if z == zoom:
            return present
        level = [(2 * x + dx, 2 * y + dy) for x, y in present for dx in (0, 1) for dy in (0, 1)]
    return []


def stitch(pieces, simplify_deg: float = 0.002) -> dict:
    """``{(layer, id): geometry}`` from ``(layer, id, geometry)`` pieces across tiles."""
    from collections import defaultdict

    from shapely.ops import unary_union

    parts: dict = defaultdict(list)
    for layer, ident, g in pieces:
        parts[(layer, ident)].append(g)
    return {k: unary_union(v).simplify(simplify_deg) for k, v in parts.items()}
