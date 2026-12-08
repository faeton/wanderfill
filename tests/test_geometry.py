"""Polygons that are not boxes: holes, islands, notches, borders, and how a point is placed.

No network: the tile server is ``test_cache._Tiles``. The shapes are drawn in tile units
(0..4096, y up from the south edge) in the tile that holds ``HERE``, and every answer is
checked against where the point was put. With ``--record-conformance`` these are also the
geometry the Swift port is held to: its own point-in-polygon and distance against GEOS's.
"""

from __future__ import annotations

import pytest
from test_cache import HERE, _east, _home, _resolver, _Tiles

from wanderfill.geo.tiles import tile_bounds

mvt = pytest.importorskip("mapbox_vector_tile")
shapely = pytest.importorskip("shapely.geometry")


def tile(*regions):
    """One tile of regions: ``(id, geometry)`` in tile units."""
    return mvt.encode([{"name": "regions", "features": [
        {"geometry": geom, "properties": {"id": rid}} for rid, geom in regions]}])


def at(x: float, y: float, z: int = 10) -> tuple[float, float]:
    """The (lat, lon) of a place in tile units of ``HERE``'s tile, as the reader maps it."""
    _, tx, ty = _home(z=z)
    west, south, east, north = tile_bounds(tx, ty, z)
    return (north - south) / 4096 * y + south, (east - west) / 4096 * x + west


def box(x0, y0, x1, y1):
    return shapely.box(x0, y0, x1, y1)


WHOLE = (0, 0, 4096, 4096)
LAKE = box(1000, 1000, 2000, 2000)  # a hole in the middle of a region


def placed(tmp_path, monkeypatch, tiles: dict, point, catalogue=(1, 2)):
    net = _Tiles(monkeypatch)
    net.at = tiles
    return _resolver(tmp_path, catalogue).from_tiles(*point)


def test_a_point_in_a_hole_is_not_in_the_region(tmp_path, monkeypatch):
    """A lake that is another region's, or nobody's: the point is beside the region, and
    how far is measured to the shore of the lake, not to the outer edge."""
    region = shapely.Polygon(box(*WHOLE).exterior, [LAKE.exterior])
    got = placed(tmp_path, monkeypatch, {_home(): tile((1, region))}, at(1500, 1500))
    assert (got.method, got.region) == ("tile_nearest", 1)
    assert 0.04 < got.distance_deg < 0.05, "500 tile units to the nearest shore"
    inside = placed(tmp_path / "b", monkeypatch, {_home(): tile((1, region))}, at(500, 500))
    assert (inside.method, inside.distance_deg) == ("tile_interior", 0.0)


def test_a_point_on_the_shore_of_a_hole_is_in_the_region(tmp_path, monkeypatch):
    region = shapely.Polygon(box(*WHOLE).exterior, [LAKE.exterior])
    for x, y in ((1000, 1500), (2000, 2000), (1500, 2000)):
        got = placed(tmp_path / f"{x}-{y}", monkeypatch, {_home(): tile((1, region))}, at(x, y))
        assert (got.method, got.region) == ("tile_interior", 1), (x, y)


def test_a_region_in_a_hole_takes_the_point(tmp_path, monkeypatch):
    outer = shapely.Polygon(box(*WHOLE).exterior, [LAKE.exterior])
    got = placed(tmp_path, monkeypatch, {_home(): tile((1, outer), (2, LAKE))}, at(1500, 1500))
    assert (got.method, got.region) == ("tile_interior", 2)


def test_islands_are_one_region_and_the_strait_is_not(tmp_path, monkeypatch):
    islands = shapely.MultiPolygon([box(0, 0, 1000, 1000), box(3000, 3000, 4000, 4000)])
    tiles = {_home(): tile((1, islands))}
    assert placed(tmp_path / "a", monkeypatch, tiles, at(3500, 3500)).method == "tile_interior"
    strait = placed(tmp_path / "b", monkeypatch, tiles, at(2000, 2000))
    assert (strait.method, strait.region) == ("tile_nearest", 1)
    # The same distance to both islands' corners: 1000 units each way, on the diagonal.
    assert strait.distance_deg == pytest.approx(0.1207, abs=1e-3)


def test_a_notch_is_outside(tmp_path, monkeypatch):
    """A region shaped like a U: the point in the bay is outside it, and near all three
    sides."""
    u = shapely.Polygon([(0, 0), (4096, 0), (4096, 4096), (3000, 4096), (3000, 1000),
                         (1000, 1000), (1000, 4096), (0, 4096)])
    tiles = {_home(): tile((1, u))}
    bay = placed(tmp_path / "a", monkeypatch, tiles, at(2000, 2500))
    assert (bay.method, bay.region) == ("tile_nearest", 1)
    assert 0.08 < bay.distance_deg < 0.09, "1000 tile units to either arm"
    assert placed(tmp_path / "b", monkeypatch, tiles, at(500, 3000)).method == "tile_interior"
    assert placed(tmp_path / "c", monkeypatch, tiles, at(2000, 500)).method == "tile_interior"


def test_a_point_on_a_border_is_in_the_region_that_is_read_first(tmp_path, monkeypatch):
    """Both cover it. It is not at sea and not between them: the first one found has it."""
    west, east = box(0, 0, 2048, 4096), box(2048, 0, 4096, 4096)
    for point in (at(2048, 1000), at(2048, 0), at(2048, 4096)):
        got = placed(tmp_path / str(point), monkeypatch, {_home(): tile((1, west), (2, east))},
                     point)
        assert (got.method, got.region, got.distance_deg) == ("tile_interior", 1, 0.0)
        got = placed(tmp_path / f"r{point}", monkeypatch,
                     {_home(): tile((2, east), (1, west))}, point)
        assert (got.method, got.region) == ("tile_interior", 2)


def test_a_sliver_too_far_is_not_reached(tmp_path, monkeypatch):
    """The tolerance is 0.30 degrees: beyond it a point is at sea, and says how far."""
    sliver = box(0, 0, 100, 100)
    got = placed(tmp_path, monkeypatch, {_home(): tile((1, sliver))}, at(4000, 4000))
    assert (got.method, got.region) == ("unresolved", None)
    assert got.distance_deg > 0.30


def test_the_nearest_of_two_regions_wins_across_tiles(tmp_path, monkeypatch):
    """One region ends short of the point in its own tile; another begins nearer in the
    next tile east."""
    far, near = box(0, 0, 3000, 4096), box(100, 0, 4096, 4096)
    tiles = {_home(): tile((1, far)), _east(): tile((2, near))}
    got = placed(tmp_path, monkeypatch, tiles, HERE)
    assert (got.method, got.region) == ("tile_nearest", 2)


@pytest.mark.parametrize("x", range(250, 4096, 700))
@pytest.mark.parametrize("y", range(250, 4096, 700))
def test_every_point_of_a_grid_is_placed_as_drawn(tmp_path, monkeypatch, x, y):
    """A region with a lake, a triangle and two islands: each point of a grid is inside
    exactly what is drawn over it."""
    mainland = shapely.Polygon(box(0, 0, 2400, 2400).exterior, [LAKE.exterior])
    triangle = shapely.Polygon([(2600, 200), (4000, 200), (3300, 1900)])
    islands = shapely.MultiPolygon([box(300, 2900, 900, 3800), box(2700, 2700, 3900, 3900)])
    drawn = {1: mainland, 2: triangle, 3: islands}
    got = placed(tmp_path, monkeypatch, {_home(): tile(*drawn.items())}, at(x, y),
                 catalogue=(1, 2, 3))
    here = shapely.Point(x, y)
    over = [rid for rid, geom in drawn.items() if geom.covers(here)]
    if over:
        assert (got.method, got.region) == ("tile_interior", over[0])
    else:
        assert got.method == "tile_nearest"
        nearest = min(drawn, key=lambda rid: drawn[rid].distance(here))
        assert got.region == nearest
        # Tile units to degrees, east-west: a tile at z10 is 360/1024 of a degree wide.
        units = drawn[nearest].distance(here)
        assert got.distance_deg == pytest.approx(units * 360 / 1024 / 4096, rel=0.02)
