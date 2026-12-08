import Foundation

/// The arithmetic of the tile grid (`geo/tiles.py`): Web Mercator, tiles counted from the
/// north-west corner.
public enum TileMath {
    /// `math.radians` and `math.degrees` multiply by these, and so must we: dividing by
    /// 180 after multiplying by pi rounds differently in about one value of four.
    static let rad = Double.pi / 180.0
    static let deg = 180.0 / Double.pi

    /// `deg2tile`: the tile a point falls in.
    public static func tile(lat: Double, lon: Double, z: Int) -> (x: Int, y: Int) {
        let n = Double(1 << z)
        let x = Int((lon + 180.0) / 360.0 * n)
        let r = lat * rad
        let y = Int((1.0 - log(tan(r) + 1 / cos(r)) / .pi) / 2.0 * n)
        return (x, y)
    }

    /// `_row_lat`: the latitude of a row of tiles, or of a fraction of one, counted from
    /// the north.
    public static func rowLat(_ y: Double, z: Int) -> Double {
        atan(sinh(.pi * (1 - 2 * y / Double(1 << z)))) * deg
    }

    /// `tile_bounds`: west, south, east, north in degrees.
    public static func bounds(x: Int, y: Int, z: Int)
        -> (west: Double, south: Double, east: Double, north: Double)
    {
        let n = Double(1 << z)
        let west = Double(x) / n * 360.0 - 180.0
        let east = Double(x + 1) / n * 360.0 - 180.0
        return (west, rowLat(Double(y + 1), z: z), east, rowLat(Double(y), z: z))
    }

    /// `neighbourhood`: the tile containing a point, plus a ring around it. Needed because
    /// a point near a tile's edge can be closest to a polygon that lives next door: the
    /// failure that loses coastal and border coordinates.
    ///
    /// In the order Python walks its set of them (`PySetOrder`), which decides what is
    /// asked for before a search stops.
    public static func neighbourhood(lat: Double, lon: Double, z: Int, ring: Int = 1)
        -> [(x: Int, y: Int)]
    {
        let (x, y) = tile(lat: lat, lon: lon, z: z)
        var added: [(Int, Int)] = []
        for dx in stride(from: -ring, through: ring, by: 1) {
            for dy in stride(from: -ring, through: ring, by: 1) { added.append((x + dx, y + dy)) }
        }
        return PySetOrder.order(added).map { (x: $0.0, y: $0.1) }
    }

    /// `haversine_km`
    public static func haversineKm(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double)
        -> Double
    {
        let R = 6371.0088
        let p1 = aLat * rad, p2 = bLat * rad
        let dp = p2 - p1
        let dl = (bLon - aLon) * rad
        // `** 2` is the C library's `pow`, which is within an ulp and not always `x * x`.
        let h = pow(sin(dp / 2), 2) + cos(p1) * cos(p2) * pow(sin(dl / 2), 2)
        return 2 * R * asin(sqrt(h))
    }
}
