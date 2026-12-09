import Foundation
import WanderModel

/// A point in degrees: `x` is the longitude, `y` the latitude.
public struct GeoPoint: Sendable, Hashable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A polygon: its outer ring and its holes, each closed (the first point again at the end).
public struct GeoPolygon: Sendable, Equatable {
    public let shell: [GeoPoint]
    public let holes: [[GeoPoint]]

    public init(shell: [GeoPoint], holes: [[GeoPoint]] = []) {
        self.shell = shell
        self.holes = holes
    }
}

/// One feature's geometry in degrees, and the three questions the resolver asks of it:
/// does it cover a point, how far is it from one, and what box is it in. They are
/// shapely's `covers`, `distance` and `bounds`, in the plane of longitude and latitude.
///
/// Ours, not a library (docs/swift-rebuild.md, section 4.3).
public enum GeoShape: Sendable, Equatable {
    case points([GeoPoint])
    case lines([[GeoPoint]])
    case polygons([GeoPolygon])

    /// True when the point is inside or on the boundary. A point on the edge of a hole is
    /// covered; one inside a hole is not.
    public func covers(_ p: GeoPoint) -> Bool {
        switch self {
        case .points(let pts): return pts.contains(p)
        case .lines(let lines): return lines.contains { Self.distance(p, toPath: $0) == 0 }
        case .polygons(let polys): return polys.contains { Self.covers($0, p) }
        }
    }

    /// 0 for a point it covers; else the distance to the nearest of its points, in
    /// degrees. `nan` for an empty shape, as shapely answers, which is nearer than nothing.
    public func distance(to p: GeoPoint) -> Double {
        switch self {
        case .points(let pts):
            return pts.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? .nan
        case .lines(let lines):
            return lines.filter { !$0.isEmpty }.map { Self.distance(p, toPath: $0) }.min() ?? .nan
        case .polygons(let polys):
            var best = Double.nan
            for poly in polys where !poly.shell.isEmpty {
                if Self.covers(poly, p) { return 0 }
                for ring in [poly.shell] + poly.holes {
                    let d = Self.distance(p, toPath: ring)
                    if best.isNaN || d < best { best = d }
                }
            }
            return best
        }
    }

    /// west, south, east, north; `nil` for an empty shape.
    public var bounds: (west: Double, south: Double, east: Double, north: Double)? {
        let all: [GeoPoint]
        switch self {
        case .points(let pts): all = pts
        case .lines(let lines): all = lines.flatMap { $0 }
        case .polygons(let polys): all = polys.flatMap(\.shell)
        }
        guard let first = all.first else { return nil }
        var b = (west: first.x, south: first.y, east: first.x, north: first.y)
        for p in all {
            b.west = min(b.west, p.x)
            b.east = max(b.east, p.x)
            b.south = min(b.south, p.y)
            b.north = max(b.north, p.y)
        }
        return b
    }

    // -- the arithmetic -------------------------------------------------------------------

    static func covers(_ poly: GeoPolygon, _ p: GeoPoint) -> Bool {
        switch locate(p, in: poly.shell) {
        case .outside: return false
        case .boundary: return true
        case .inside: break
        }
        for hole in poly.holes where locate(p, in: hole) == .inside { return false }
        return true
    }

    enum Location { case inside, boundary, outside }

    /// Where a point is with respect to one ring: on it, or inside by the even-odd rule.
    static func locate(_ p: GeoPoint, in ring: [GeoPoint]) -> Location {
        guard ring.count >= 2 else { return .outside }
        var inside = false
        for i in 0..<(ring.count - 1) {
            let a = ring[i], b = ring[i + 1]
            if onSegment(p, a, b) { return .boundary }
            // A ray to the east: an edge counts when its ends are on either side of the
            // point's latitude and it crosses to the east of the point.
            if (a.y > p.y) != (b.y > p.y) {
                let x = a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)
                if x > p.x { inside.toggle() }
            }
        }
        return inside ? .inside : .outside
    }

    static func onSegment(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> Bool {
        let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
        guard cross == 0 else { return false }
        return p.x >= min(a.x, b.x) && p.x <= max(a.x, b.x)
            && p.y >= min(a.y, b.y) && p.y <= max(a.y, b.y)
    }

    static func distance(_ p: GeoPoint, toPath path: [GeoPoint]) -> Double {
        guard let first = path.first else { return .nan }
        if path.count == 1 { return hypot(first.x - p.x, first.y - p.y) }
        var best = Double.infinity
        for i in 0..<(path.count - 1) { best = min(best, distance(p, path[i], path[i + 1])) }
        return best
    }

    /// From a point to a segment.
    static func distance(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let length2 = dx * dx + dy * dy
        if length2 == 0 { return hypot(p.x - a.x, p.y - a.y) }
        let t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / length2
        if t <= 0 { return hypot(p.x - a.x, p.y - a.y) }
        if t >= 1 { return hypot(p.x - b.x, p.y - b.y) }
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// One feature of a tile, ready to be asked about: its properties and its shape in
/// degrees.
public struct TileShape: Sendable, Equatable {
    public let properties: JSONObject
    public let shape: GeoShape

    public init(properties: JSONObject, shape: GeoShape) {
        self.properties = properties
        self.shape = shape
    }
}

extension MVTTile {
    /// `TileReader.polygons`: every feature of every layer, in degrees.
    ///
    /// Latitude is a straight line from the tile's south edge to its north, which Mercator
    /// is not: the middle of a tile comes out nearer the equator than it is, by at most
    /// 15 m at z10. Coordinates are resolved at z10 and cached rounded to three decimals,
    /// which is more, and the answers on disk were made with this, so it stays.
    /// `seriesPoints`, from which a radius is measured, is exact.
    public func shapes(x: Int, y: Int, z: Int) -> [TileShape] {
        let b = TileMath.bounds(x: x, y: y, z: z)
        var out: [TileShape] = []
        for layer in layers {
            let extent = Double(layer.extent)
            let sx = (b.east - b.west) / extent, sy = (b.north - b.south) / extent
            func at(_ c: [Int]) -> GeoPoint {
                GeoPoint(x: sx * Double(c[0]) + b.west, y: sy * Double(c[1]) + b.south)
            }
            func path(_ r: [[Int]]) -> [GeoPoint] { r.map(at) }
            func polygon(_ rings: [[[Int]]]) -> GeoPolygon {
                GeoPolygon(shell: rings.first.map(path) ?? [], holes: rings.dropFirst().map(path))
            }
            for f in layer.features {
                let shape: GeoShape
                switch f.geometry {
                case .point(let p): shape = .points([at(p)])
                case .multiPoint(let p): shape = .points(path(p))
                case .lineString(let l): shape = .lines([path(l)])
                case .multiLineString(let l): shape = .lines(l.map(path))
                case .polygon(let p): shape = .polygons([polygon(p)])
                case .multiPolygon(let p): shape = .polygons(p.map(polygon))
                }
                out.append(TileShape(properties: f.properties, shape: shape))
            }
        }
        return out
    }

    /// Every series object of the tile, as the tile has it: in tile units, with no place
    /// on the map yet. What `seriesPoints` is made from, and what a harvest reads to know
    /// which tile an object belongs to.
    public func seriesFeatures() throws(GeoError) -> [SeriesFeature] {
        var out: [SeriesFeature] = []
        for layer in layers {
            for f in layer.features {
                guard case .point(let p) = f.geometry, let idValue = f.properties["id"] else { continue }
                guard let id = Convert.int(idValue),
                      let series = Convert.int(f.properties["series_id"] ?? .int(0))
                else { throw GeoError("a series object whose id is not a number") }
                out.append(SeriesFeature(id: id, seriesID: series,
                                         name: f.properties["name"].map(Py.str) ?? "",
                                         x: p[0], y: p[1], extent: layer.extent))
            }
        }
        return out
    }

    /// `TileReader.series_points`: every series object of the tile.
    ///
    /// The latitude is the exact inverse of the projection: a straight line from edge to
    /// edge is up to 60 m off in the middle of a tile at z9, and these points are what the
    /// radius of an offer is measured from.
    public func seriesPoints(x: Int, y: Int, z: Int) throws(GeoError) -> [SeriesPoint] {
        try seriesFeatures().map { f in
            let at = f.place(x: x, y: y, z: z)
            return SeriesPoint(id: f.id, seriesID: f.seriesID, name: f.name, lat: at.lat, lon: at.lon)
        }
    }

    /// One object of one series inside its tile.
    public struct SeriesFeature: Sendable, Equatable {
        public let id: Int
        public let seriesID: Int
        public let name: String
        /// Tile units, `y` counted up from the south edge. Either can lie outside
        /// 0...extent: a tile also carries the objects just past its edges.
        public let x: Int
        public let y: Int
        public let extent: Int

        /// Where it is, given which tile it was read from.
        public func place(x tileX: Int, y tileY: Int, z: Int) -> (lat: Double, lon: Double) {
            let b = TileMath.bounds(x: tileX, y: tileY, z: z)
            let extent = Double(extent)
            // The decoder counts up from the south edge, and tiles down.
            return (TileMath.rowLat(Double(tileY + 1) - Double(y) / extent, z: z),
                    b.west + (b.east - b.west) * (Double(x) / extent))
        }
    }
}

/// One object of one series, with where it is.
public struct SeriesPoint: Sendable, Equatable {
    public let id: Int
    public let seriesID: Int
    public let name: String
    public let lat: Double
    public let lon: Double

    public init(id: Int, seriesID: Int, name: String, lat: Double, lon: Double) {
        self.id = id
        self.seriesID = seriesID
        self.name = name
        self.lat = lat
        self.lon = lon
    }
}

/// A tile or a cache that holds something its reader cannot use. Python falls over these
/// with a `ValueError` or a `TypeError` of its own.
public struct GeoError: Error, Sendable, Equatable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Python's `int(x)` and `float(x)` on a JSON value, for ids and coordinates that arrive
/// as numbers or as their text.
enum Convert {
    static func int(_ v: JSONValue) -> Int? {
        switch v {
        case .int(let n): return n
        case .bool(let b): return b ? 1 : 0
        case .double(let d):
            guard d.isFinite, abs(d) < 9.2e18 else { return nil }
            return Int(d.rounded(.towardZero))
        case .string(let s):
            guard let text = s.string else { return nil }
            let t = text.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, t.unicodeScalars.enumerated().allSatisfy({ i, c in
                ("0"..."9").contains(c) || (i == 0 && (c == "-" || c == "+"))
            }) else { return nil }
            return Int(t.hasPrefix("+") ? String(t.dropFirst()) : t)
        default: return nil
        }
    }

    static func double(_ v: JSONValue) -> Double? {
        switch v {
        case .int(let n): return Double(n)
        case .bool(let b): return b ? 1 : 0
        case .double(let d): return d
        case .string(let s): return s.string.flatMap(double)
        default: return nil
        }
    }

    /// `float("  1.5 ")`: decimal only, white space around.
    static func double(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !t.lowercased().contains("x"), !t.contains("_") else { return nil }
        return Double(t)
    }
}
