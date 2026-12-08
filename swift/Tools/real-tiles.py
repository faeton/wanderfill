"""Real map tiles through the Python package, for the Swift port to be compared with.

The conformance fixtures hold tiles that tests drew: boxes, a lake, islands. Real tiles
are another encoder's work, with hundreds of features, clipped polygons and buffers past
the tile's edge. This reads tiles somebody fetched into a directory and writes, beside
them, what Python makes of each: the decoded tile's digest, and for a grid of points over
the tile, which features cover each point and how far the others are (GEOS).

    python3 swift/Tools/real-tiles.py DIR     # DIR holds <layer>_<z>_<x>_<y>.pbf
    WANDERFILL_REAL_TILES=DIR swift test --filter realTiles

Nothing is fetched here and nothing is committed: the polygons are NomadMania's. Fetch a
few public tiles yourself, for example

    curl -o regions_5_17_10.pbf https://maps.nomadmania.travel/tiles/regions/5/17/10.pbf

Run with the package's venv (it needs the geo extra).
"""

from __future__ import annotations

import gzip
import hashlib
import json
import sys
from pathlib import Path

from shapely.geometry import Point

from wanderfill.geo.tiles import TileReader, tile_bounds

GRID = 24


class One(TileReader):
    """A reader of the one tile it was handed."""

    def _load(self, *key):
        return self.one


def main() -> int:
    folder = Path(sys.argv[1])
    out = {}
    for path in sorted(folder.glob("*.pbf")):
        layer, z, x, y = path.stem.rsplit("_", 3)
        z, x, y = int(z), int(x), int(y)
        data = path.read_bytes()
        data = gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data
        tile = TileReader._parse(data)
        if tile is None:
            print(f"{path.name}: not a tile", file=sys.stderr)
            continue

        reader = One(folder / ".cache", memo=0)
        reader.one = data, tile
        shapes = list(reader.polygons(layer, z, x, y))
        west, south, east, north = tile_bounds(x, y, z)
        points = []
        for i in range(GRID):
            for j in range(GRID):
                lon = west + (east - west) * (i + 0.5) / GRID
                lat = south + (north - south) * (j + 0.5) / GRID
                pt = Point(lon, lat)
                covering = [n for n, (_, g) in enumerate(shapes) if g.covers(pt)]
                near = [g.distance(pt) for _, g in shapes]
                points.append({"lat": lat, "lon": lon, "covering": covering,
                               "nearest": min(near) if near else None})
        out[path.name] = {
            "layer": layer, "z": z, "x": x, "y": y,
            "tile_sha256": hashlib.sha256(json.dumps(tile, allow_nan=True).encode()).hexdigest(),
            "features": len(shapes),
            "bounds": [list(g.bounds) for _, g in shapes],
            "points": points,
            "series": [[p.id, p.series_id, p.name, p.lat, p.lon]
                       for p in reader.series_points(z, x, y)] if layer == "series2" else None,
        }
        print(f"{path.name}: {len(shapes)} features")
    (folder / "expected.json").write_text(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
