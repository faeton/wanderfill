import Foundation
import WanderModel

/// How a coordinate was placed (`Method` in `geo/resolve.py`). A cache can hold a word
/// this version does not know; it is kept as it was written.
public struct ResolutionMethod: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    /// The geocoder's answer, and the catalogue still has that region.
    public static let geocoder = ResolutionMethod(rawValue: "geocoder")
    /// Inside a polygon of the live tiles.
    public static let tileInterior = ResolutionMethod(rawValue: "tile_interior")
    /// Outside every polygon, and within the tolerance of the nearest one.
    public static let tileNearest = ResolutionMethod(rawValue: "tile_nearest")
    /// Open water, or a flight. Not snapped to the nearest land.
    public static let unresolved = ResolutionMethod(rawValue: "unresolved")
    /// A map tile did not arrive: neither resolved nor ocean.
    public static let tileError = ResolutionMethod(rawValue: "tile_error")
}

/// What became of one coordinate, as three states and not two (docs/swift-rebuild.md,
/// section 5.6, R8).
public enum Placement: Sendable, Equatable {
    case region(RegionID, method: ResolutionMethod, distance: Double, stale: Bool)
    /// Open water or a flight. Not ocean proven, and never snapped to land.
    case unresolved(stale: Bool)
    /// A tile was missing: no region, never cached, asked again by the next run. Nothing
    /// is planned near it.
    case tileError
}

/// One coordinate and how it was resolved (`Resolution`).
public struct Resolution: Sendable, Equatable {
    public let lat: Double
    public let lon: Double
    public let region: Int?
    public let method: ResolutionMethod
    public let distanceDeg: Double
    /// Inside a polygon whose id the catalogue does not have, and inside none that it has:
    /// the map is newer than the catalogue, and `region` is at best a neighbour.
    public let stale: Bool

    public init(lat: Double, lon: Double, region: Int?, method: ResolutionMethod,
                distanceDeg: Double = 0.0, stale: Bool = false) {
        self.lat = lat
        self.lon = lon
        self.region = region
        self.method = method
        self.distanceDeg = distanceDeg
        self.stale = stale
    }

    /// True when the point is inside a polygon and not merely near one.
    public var confident: Bool { method == .geocoder || method == .tileInterior }

    /// True when a map tile was missing, so "no region" says nothing about the place.
    public var unread: Bool { method == .tileError }

    public var placement: Placement {
        if unread { return .tileError }
        if let region {
            return .region(RegionID(raw: region), method: method, distance: distanceDeg, stale: stale)
        }
        return .unresolved(stale: stale)
    }
}

/// Turning coordinates into region ids one can write (`geo/resolve.py`).
///
/// The reverse geocoder is convenient and partly wrong: about one id in seven that it
/// returns no longer exists. So resolution has three steps, and every result says which
/// one produced it:
///
/// 1. the geocoder's answer, kept only if the catalogue still has that id;
/// 2. point-in-polygon against the live tiles;
/// 3. for a point in no polygon, the nearest one within a stated tolerance.
///
/// A point that survives all three is left unresolved: a flight, or open ocean. Snapping
/// it to the nearest land would invent travel. And a point whose tile could not be read
/// is neither: it is `tileError`.
public actor RegionResolver {
    /// Which region ids exist. A polygon or a geocoder answer with another id answers
    /// nothing.
    public let catalogue: Set<Int>
    public let tiles: any TileSource
    /// z10 or z11: fine enough that polygons are not badly simplified, coarse enough that
    /// a continent does not cost ten thousand requests.
    public let zoom: Int
    /// How far outside every polygon a point may fall and still be given to the nearest
    /// one, in degrees. Coastal photographs land in the sea often enough that none loses
    /// real travel; too much invents it.
    public let tolerance: Double
    public let layer: String
    /// Ids the tiles carry that the catalogue does not. Not empty means the catalogue is
    /// older than the tiles.
    public private(set) var unknownIDs: Set<Int> = []

    public init(catalogue: Set<Int>, tiles: any TileSource, zoom: Int = 10,
                tolerance: Double = 0.30, layer: String = "regions") {
        self.catalogue = catalogue
        self.tiles = tiles
        self.zoom = zoom
        self.tolerance = tolerance
        self.layer = layer
    }

    /// `from_geocoder`: the region in a `location/get-region` reply, if it is real.
    ///
    /// The reply's shape depends on `share`. With `share=0`, the only way this package
    /// calls it, the server answers `{"region": 181}`; without, `{"nm": {"id": 181}, ...}`.
    /// Reading only the second resolves nothing, which looks like a data problem and is
    /// a parsing one. Both are read. `-1` is the server's word for open water.
    public nonisolated func fromGeocoder(_ raw: JSONValue) throws(GeoError) -> Int? {
        guard case .object(let o) = raw else { throw GeoError("the geocoder's answer is not an object") }
        var rid = o["region"] ?? .null
        if rid == .null {
            if case .object(let nm)? = o["nm"] { rid = nm["id"] ?? .null }
        }
        if rid == .null { return nil }
        guard let id = Convert.int(rid) else { throw GeoError("the geocoder's region is not a number") }
        return catalogue.contains(id) ? id : nil
    }

    /// `from_tiles`: point-in-polygon against the live tiles, then the nearest within the
    /// tolerance.
    ///
    /// `ring: 0` looks only in the tile the point falls in. That is wrong for coastal and
    /// border points, right for nearly all the others, and nine times cheaper.
    ///
    /// A point inside a polygon that was read is answered, whatever else failed.
    /// Otherwise one failed tile makes the answer `tileError`, even with a candidate in
    /// reach: the tile that did not arrive may hold the region the point is in.
    public func fromTiles(lat: Double, lon: Double, ring: Int = 1) async throws(GeoError) -> Resolution {
        let point = GeoPoint(x: lon, y: lat)
        var best: (id: Int, distance: Double)?
        var failed = false, stale = false
        for (x, y) in TileMath.neighbourhood(lat: lat, lon: lon, z: zoom, ring: ring) {
            let (shapes, tileFailed) = await tiles.shapes(TileKey(layer, zoom, x, y))
            for shape in shapes {
                guard let rid = try Self.regionID(shape.properties) else { continue }
                if !catalogue.contains(rid) {
                    unknownIDs.insert(rid)
                    stale = stale || shape.shape.covers(point)
                    continue
                }
                if shape.shape.covers(point) {
                    return Resolution(lat: lat, lon: lon, region: rid, method: .tileInterior)
                }
                let d = shape.shape.distance(to: point)
                if d < (best?.distance ?? .infinity) { best = (rid, d) }
            }
            failed = failed || tileFailed
        }
        if failed { return Resolution(lat: lat, lon: lon, region: nil, method: .tileError) }
        if let best, best.distance <= tolerance {
            return Resolution(lat: lat, lon: lon, region: best.id, method: .tileNearest,
                              distanceDeg: best.distance, stale: stale)
        }
        // `best_dist if best_id else 0.0`: region 0 is no region to Python either.
        let distance = best.map { $0.id != 0 ? $0.distance : 0.0 } ?? 0.0
        return Resolution(lat: lat, lon: lon, region: nil, method: .unresolved,
                          distanceDeg: distance, stale: stale)
    }

    /// `props.get("id") or props.get("region_id")`, as a number.
    static func regionID(_ properties: JSONObject) throws(GeoError) -> Int? {
        var rid = properties["id"] ?? .null
        if !Py.truthy(rid) { rid = properties["region_id"] ?? .null }
        if rid == .null { return nil }
        guard let id = Convert.int(rid) else {
            throw GeoError("a region of the map has an id that is not a number")
        }
        return id
    }

    /// `resolve`: the full pipeline. The geocoder is trusted only when its answer still
    /// exists.
    public func resolve(lat: Double, lon: Double, geocoded: JSONValue? = nil)
        async throws(GeoError) -> Resolution
    {
        if let geocoded, let rid = try fromGeocoder(geocoded) {
            return Resolution(lat: lat, lon: lon, region: rid, method: .geocoder)
        }
        return try await fromTiles(lat: lat, lon: lon)
    }

    /// `resolve_many`: a whole library's coordinates from tiles alone.
    ///
    /// Points are visited in tile order, so the reader's memory holds the tile being asked
    /// about. The first pass looks only inside the point's own tile and widens to the ring
    /// for the few that miss: coasts, borders, flights. A point whose own tile failed is
    /// widened too: the polygon it is in may be drawn past the edge of a tile that was
    /// read. The geocoder is not used here at all.
    public func resolveMany(_ coords: [(lat: Double, lon: Double)],
                            onProgress: (@Sendable (Int, Int) -> Void)? = nil)
        async throws(GeoError) -> [Resolution]
    {
        var seen = Set<GeoPoint>()
        var todo: [(lat: Double, lon: Double, tile: (x: Int, y: Int))] = []
        for c in coords where seen.insert(GeoPoint(x: c.lon, y: c.lat)).inserted {
            todo.append((c.lat, c.lon, TileMath.tile(lat: c.lat, lon: c.lon, z: zoom)))
        }
        todo.sort { ($0.tile.x, $0.tile.y, $0.lat, $0.lon) < ($1.tile.x, $1.tile.y, $1.lat, $1.lon) }
        var out: [Resolution] = []
        for (i, c) in todo.enumerated() {
            var r = try await fromTiles(lat: c.lat, lon: c.lon, ring: 0)
            if r.method != .tileInterior { r = try await fromTiles(lat: c.lat, lon: c.lon, ring: 1) }
            out.append(r)
            onProgress?(i + 1, todo.count)
        }
        return out
    }
}

/// How large the region containing a point is, and which regions are too small to cross
/// on foot.
public enum RegionExtent {
    /// `region_extent_km`: roughly how far across the region containing this point is.
    ///
    /// Needed to tell "this region is too small to walk a kilometre across" from "this
    /// person did not leave their hotel", which look identical in a photo library.
    /// Measured as the diagonal of the polygon's bounding box in the tiles around a known
    /// interior point, at a coarse zoom: an over-estimate for a region shaped like an L,
    /// which is the safe direction.
    ///
    /// 0 when the polygon cannot be found, or when a tile it may lie in could not be
    /// read: part of a region measures small. Read 0 as "do not grant the exemption".
    public static func km(_ tiles: any TileSource, lat: Double, lon: Double, region: Int,
                          zoom: Int = 8, layer: String = "regions") async throws(GeoError) -> Double
    {
        var box: (west: Double, south: Double, east: Double, north: Double)?
        for (x, y) in TileMath.neighbourhood(lat: lat, lon: lon, z: zoom) {
            let (shapes, failed) = await tiles.shapes(TileKey(layer, zoom, x, y))
            for shape in shapes {
                guard let rid = try RegionResolver.regionID(shape.properties), rid == region,
                      let b = shape.shape.bounds else { continue }
                box = box.map { (min($0.west, b.west), min($0.south, b.south),
                                 max($0.east, b.east), max($0.north, b.north)) } ?? b
            }
            if failed { return 0.0 }
        }
        guard let box else { return 0.0 }
        return TileMath.haversineKm(box.south, box.west, box.north, box.east)
    }

    /// `small_regions`: which of these regions are too small to cross on foot.
    public static func small(_ tiles: any TileSource, candidates: [Int: (lat: Double, lon: Double)],
                             thresholdKm: Double, zoom: Int = 8) async throws(GeoError) -> Set<Int>
    {
        var out = Set<Int>()
        for (rid, at) in candidates.sorted(by: { $0.key < $1.key }) {
            let km = try await km(tiles, lat: at.lat, lon: at.lon, region: rid, zoom: zoom)
            if km > 0.0, km <= thresholdKm { out.insert(rid) }
        }
        return out
    }
}
