import Foundation
import WanderModel

// Geometry for the region sheet and the Explore view, from the public tiles alone
// (docs/swift-rebuild.md, section 11.2): which series objects are inside a region, and
// which regions that are not visited are nearest to a point.
//
// No token is in any of it, and `location/get-region` is never asked: a position that is
// looked up here stays on the device, apart from which tiles are fetched (section 10.3).
//
// Nothing here says a place was visited. "Inside the region" is where an object is on the
// map, and "nearest" is a distance. Neither is an offer, a grade or a score.
//
// Every answer says what it could not read (R8). A tile that did not arrive is in the
// answer by name, and what would have come from it is "not known", never "not there".

/// Something with an id and a place: a series object from a `series2` tile (`SeriesPoint`)
/// or from a harvested file of them.
public protocol PlacedObject: Sendable {
    var id: Int { get }
    var seriesID: Int { get }
    var lat: Double { get }
    var lon: Double { get }
}

extension SeriesPoint: PlacedObject {}

/// One tile of the grid at the zoom of whatever holds it.
public struct TileXY: Sendable, Hashable {
    public let x: Int
    public let y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

/// The tiles one region is drawn in, found by walking outwards from a point inside it.
public struct RegionWalk: Sendable, Equatable {
    public let region: RegionID
    public let zoom: Int
    /// The tiles that hold a part of the region, in the order they were found.
    public let tiles: [TileXY]
    /// The box around the parts that were found, in degrees. `nil` when none was.
    public let west: Double?
    public let south: Double?
    public let east: Double?
    public let north: Double?
    /// Tiles on the way that did not arrive. The region may go on into any of them.
    public let unread: [TileKey]
    /// The walk stopped at its limit of tiles with more of the region ahead.
    public let truncated: Bool

    /// False when the starting point's tile holds no part of the region.
    public var found: Bool { !tiles.isEmpty }

    /// Whether `tiles` is all of what can be reached. Even then it is only that: a part
    /// of the region that no chain of neighbouring tiles joins to the starting point (an
    /// island far out) was never walked to.
    public var complete: Bool { found && unread.isEmpty && !truncated }

    func contains(lat: Double, lon: Double) -> Bool {
        guard let west, let south, let east, let north else { return false }
        return lat >= south && lat <= north && lon >= west && lon <= east
    }
}

/// Which of some objects are inside one region.
public struct ObjectsInRegion<Object: PlacedObject>: Sendable {
    /// Inside or on the border of the region as its tile draws it, in the order given.
    public let inside: [Object]
    /// In a tile that did not arrive: not known to be inside or outside.
    public let notRead: [Object]
    public let walk: RegionWalk

    /// False when the list may be short: a tile was not read, or the walk was cut. A
    /// short list is shown as short, not as the whole of it.
    public var complete: Bool { walk.complete && notRead.isEmpty }
}

/// The regions nearest to a point that are not marked visited.
public struct NearestRegions: Sendable, Equatable {
    public struct Near: Sendable, Equatable, Identifiable {
        public let id: RegionID
        /// To the nearest point of the region as the tiles draw it; 0 when the point is
        /// inside it.
        public let km: Double
    }

    /// By distance, nearest first; at the same distance, by id. No score, nothing weighed.
    public let regions: [Near]
    /// Every region nearer than this that is in the catalogue and not visited is in
    /// `regions`, unless the list was cut at its limit. Beyond it nothing was looked at,
    /// or a tile did not arrive.
    public let provenKm: Double
    /// Tiles in the area that did not arrive. `provenKm` stops short of the nearest one.
    public let unread: [TileKey]
    /// Ids the tiles draw that the catalogue does not have. Not listed: they have no name
    /// to show and nothing to mark.
    public let unknownIDs: Set<Int>
}

public enum RegionGeometry {
    /// Kilometres in a degree of latitude, on the sphere `TileMath.haversineKm` uses.
    static let kmPerDegree = 6371.0088 * Double.pi / 180.0

    // -- the tiles of a region ------------------------------------------------------------

    /// Walks the tiles of `layer` at `zoom` outwards from the tile of `seed`, through
    /// every neighbour of a tile that holds a part of the region, the diagonal ones too.
    ///
    /// `seed` is a point inside the region: where the map was tapped. The walk stops
    /// after `maxTiles` tiles that hold the region and says so (`truncated`): a region
    /// the size of a continent is thousands of tiles at z9, and each is a request.
    public static func walk(_ region: RegionID, from seed: (lat: Double, lon: Double),
                            tiles: any TileSource, zoom: Int = 9, maxTiles: Int = 400,
                            layer: String = "regions") async throws(GeoError) -> RegionWalk
    {
        let n = 1 << zoom
        let start = TileMath.tile(lat: seed.lat, lon: seed.lon, z: zoom)
        var queue = [TileXY(x: start.x, y: start.y)]
        var seen = Set(queue)
        var present: [TileXY] = []
        var unread: [TileKey] = []
        var box: (west: Double, south: Double, east: Double, north: Double)?
        var truncated = false
        var head = 0
        while head < queue.count {
            let at = queue[head]
            head += 1
            let key = TileKey(layer, zoom, at.x, at.y)
            let (shapes, failed) = await tiles.shapes(key)
            if failed { unread.append(key) }
            var here = false
            for shape in shapes {
                guard try RegionResolver.regionID(shape.properties) == region.raw,
                      let b = shape.shape.bounds else { continue }
                here = true
                box = box.map { (min($0.west, b.west), min($0.south, b.south),
                                 max($0.east, b.east), max($0.north, b.north)) } ?? b
            }
            guard here else { continue }
            if present.count >= maxTiles {
                truncated = true
                break
            }
            present.append(at)
            for dx in -1...1 {
                for dy in -1...1 where dx != 0 || dy != 0 {
                    let y = at.y + dy
                    guard y >= 0, y < n else { continue }
                    // Across the antimeridian the grid goes on at its other edge.
                    let next = TileXY(x: ((at.x + dx) % n + n) % n, y: y)
                    if seen.insert(next).inserted { queue.append(next) }
                }
            }
        }
        return RegionWalk(region: region, zoom: zoom, tiles: present, west: box?.west,
                          south: box?.south, east: box?.east, north: box?.north,
                          unread: unread, truncated: truncated)
    }

    // -- objects inside a region ----------------------------------------------------------

    /// Which of `objects` are inside `region`.
    ///
    /// An object is inside when the part of the region drawn in the object's own tile
    /// covers it, border included. Each object is asked of one tile, at the zoom of the
    /// walk (z9: the zoom the series are harvested at, a little coarser at a border than
    /// the z10 a photo is placed with).
    ///
    /// `objects` can be every object there is: only those in the region's box are looked
    /// at, and no tile is fetched that the walk did not already fetch.
    public static func objects<Object: PlacedObject>(
        _ objects: [Object], in walk: RegionWalk, tiles: any TileSource, layer: String = "regions"
    ) async throws(GeoError) -> ObjectsInRegion<Object> {
        let present = Set(walk.tiles)
        let unread = Set(walk.unread.map { TileXY(x: $0.x, y: $0.y) })
        var inside: [Object] = []
        var notRead: [Object] = []
        for object in objects where walk.contains(lat: object.lat, lon: object.lon) {
            let t = TileMath.tile(lat: object.lat, lon: object.lon, z: walk.zoom)
            let at = TileXY(x: t.x, y: t.y)
            if present.contains(at) {
                let (shapes, failed) = await tiles.shapes(TileKey(layer, walk.zoom, at.x, at.y))
                // Read in the walk and not now (evicted from memory, not kept on disk): not
                // known, which is not "outside".
                if failed {
                    notRead.append(object)
                    continue
                }
                let point = GeoPoint(x: object.lon, y: object.lat)
                var covered = false
                for shape in shapes
                where try RegionResolver.regionID(shape.properties) == walk.region.raw
                    && shape.shape.covers(point)
                {
                    covered = true
                    break
                }
                if covered {
                    inside.append(object)
                    continue
                }
            }
            // Not shown to be inside. In a tile that did not arrive that is not "outside".
            if unread.contains(at) { notRead.append(object) }
        }
        return ObjectsInRegion(inside: inside, notRead: notRead, walk: walk)
    }

    /// The series objects of the tiles a region is drawn in, read from the `series2`
    /// layer at the walk's zoom, each object once. For a caller with no harvested file.
    ///
    /// `unread` names the series tiles that did not arrive: with any, the objects are not
    /// all of them. The series layer shows every object from z9 on and not below
    /// (docs/nomadmania-api.md), so a walk at a coarser zoom gives a short list here.
    public static func seriesPoints(inTilesOf walk: RegionWalk, reader: TileReader)
        async throws(GeoError) -> (points: [SeriesPoint], unread: [TileKey])
    {
        var seen = Set<SeriesItem>()
        var points: [SeriesPoint] = []
        var unread: [TileKey] = []
        for at in walk.tiles {
            let key = TileKey("series2", walk.zoom, at.x, at.y)
            let found = try await reader.seriesPoints(z: walk.zoom, x: at.x, y: at.y)
            if await reader.isFailed(key) {
                unread.append(key)
                continue
            }
            // A tile also carries the objects just past its edges.
            for p in found
            where seen.insert(SeriesItem(series: SeriesID(raw: p.seriesID), item: p.id)).inserted {
                points.append(p)
            }
        }
        return (points, unread)
    }

    // -- nearest not visited --------------------------------------------------------------

    /// The regions nearest to a point that the catalogue has and `visited` does not, as
    /// a plain list by distance.
    ///
    /// Looks at the tile of the point and a ring of tiles around it, and widens the ring
    /// until `limit` regions are found within the distance the tiles that were read
    /// vouch for, or `maxRing` is reached. A region farther than that distance is not
    /// listed: one that was not looked at may be nearer. So the list can be shorter than
    /// `limit`, and `provenKm` says how far it reaches.
    ///
    /// At z6 a tile is about 600 km across at the equator and the borders are simplified:
    /// the distances are for ordering a list and are good to a few kilometres.
    public static func nearestNotVisited(
        from point: (lat: Double, lon: Double), visited: Set<RegionID>, catalogue: Set<RegionID>,
        tiles: any TileSource, limit: Int = 10, zoom: Int = 6, maxRing: Int = 3,
        layer: String = "regions"
    ) async throws(GeoError) -> NearestRegions {
        let n = 1 << zoom
        let centre = TileMath.tile(lat: point.lat, lon: point.lon, z: zoom)
        let at = GeoPoint(x: point.lon, y: point.lat)
        var best: [Int: Double] = [:]
        var unknown = Set<Int>()
        var unread: [TileKey] = []
        var asked = Set<TileXY>()
        var result = NearestRegions(regions: [], provenKm: 0, unread: [], unknownIDs: [])
        for ring in 0...max(0, maxRing) {
            for dx in -ring...ring {
                for dy in -ring...ring {
                    let y = centre.y + dy
                    guard y >= 0, y < n else { continue }
                    let tile = TileXY(x: ((centre.x + dx) % n + n) % n, y: y)
                    guard asked.insert(tile).inserted else { continue }
                    let key = TileKey(layer, zoom, tile.x, tile.y)
                    let (shapes, failed) = await tiles.shapes(key)
                    if failed { unread.append(key) }
                    for shape in shapes {
                        guard let id = try RegionResolver.regionID(shape.properties) else { continue }
                        guard catalogue.contains(RegionID(raw: id)) else {
                            unknown.insert(id)
                            continue
                        }
                        if visited.contains(RegionID(raw: id)) { continue }
                        guard let km = km(from: at, to: shape.shape) else { continue }
                        if km < (best[id] ?? .infinity) { best[id] = km }
                    }
                }
            }
            // How far the tiles that were read reach, whichever way one goes from the point.
            var proven = reach(of: ring, around: centre, from: point, zoom: zoom)
            for key in unread {
                proven = min(proven, kmToTile(from: point, x: key.x, y: key.y, zoom: zoom,
                                              centreX: centre.x))
            }
            let near = best.filter { $0.value <= proven }
                .map { NearestRegions.Near(id: RegionID(raw: $0.key), km: $0.value) }
                .sorted { ($0.km, $0.id.raw) < ($1.km, $1.id.raw) }
            result = NearestRegions(regions: Array(near.prefix(max(0, limit))), provenKm: proven,
                                    unread: unread, unknownIDs: unknown)
            if near.count >= limit || asked.count >= n * n { break }
        }
        return result
    }

    /// The distance from a point to a shape, in kilometres; 0 when the shape covers it,
    /// `nil` for an empty shape. The nearest point is found in a plane laid on the globe
    /// at the point, and the distance to it is measured on the sphere.
    public static func km(from p: GeoPoint, to shape: GeoShape) -> Double? {
        if shape.covers(p) { return 0 }
        let paths: [[GeoPoint]]
        switch shape {
        case .points(let pts): paths = pts.map { [$0] }
        case .lines(let lines): paths = lines
        case .polygons(let polys): paths = polys.flatMap { [$0.shell] + $0.holes }
        }
        let squeeze = cos(p.y * TileMath.rad)
        // Longitudes are taken the short way round from the point.
        func local(_ q: GeoPoint) -> (x: Double, y: Double) {
            var dx = q.x - p.x
            if dx > 180 { dx -= 360 } else if dx < -180 { dx += 360 }
            return (dx * squeeze, q.y - p.y)
        }
        var best: (d: Double, x: Double, y: Double)?
        func consider(_ x: Double, _ y: Double) {
            let d = x * x + y * y
            if d < (best?.d ?? .infinity) { best = (d, x, y) }
        }
        for path in paths where !path.isEmpty {
            if path.count == 1 {
                let a = local(path[0])
                consider(a.x, a.y)
                continue
            }
            for i in 1..<path.count {
                let a = local(path[i - 1]), b = local(path[i])
                let (ex, ey) = (b.x - a.x, b.y - a.y)
                let length = ex * ex + ey * ey
                let t = length == 0 ? 0 : max(0, min(1, -(a.x * ex + a.y * ey) / length))
                consider(a.x + t * ex, a.y + t * ey)
            }
        }
        guard let best else { return nil }
        let lon = p.x + (squeeze == 0 ? 0 : best.x / squeeze)
        return TileMath.haversineKm(p.y, p.x, p.y + best.y, lon)
    }

    /// How far from the point the block of tiles `ring` around its own tile reaches at
    /// the least: the distance to the nearest edge of the block. Infinite on a side
    /// where the block runs to the pole or right round the globe.
    static func reach(of ring: Int, around centre: (x: Int, y: Int),
                      from point: (lat: Double, lon: Double), zoom: Int) -> Double
    {
        let n = 1 << zoom
        var out = Double.infinity
        if centre.y - ring > 0 {
            out = min(out, (TileMath.rowLat(Double(centre.y - ring), z: zoom) - point.lat) * kmPerDegree)
        }
        if centre.y + ring < n - 1 {
            out = min(out, (point.lat - TileMath.rowLat(Double(centre.y + ring + 1), z: zoom)) * kmPerDegree)
        }
        if 2 * ring + 1 < n {
            let west = Double(centre.x - ring) / Double(n) * 360.0 - 180.0
            let east = Double(centre.x + ring + 1) / Double(n) * 360.0 - 180.0
            out = min(out, kmToMeridian(from: point, lon: west), kmToMeridian(from: point, lon: east))
        }
        return max(0, out)
    }

    /// The least distance from a point to a meridian.
    static func kmToMeridian(from point: (lat: Double, lon: Double), lon: Double) -> Double {
        var d = abs(lon - point.lon)
        if d > 180 { d = 360 - d }
        if d >= 90 {
            // Past a quarter turn the nearest point of the meridian is a pole.
            return (90 - abs(point.lat)) * kmPerDegree
        }
        return asin(sin(d * TileMath.rad) * cos(point.lat * TileMath.rad)) * 6371.0088
    }

    /// The least distance from a point to a tile, 0 inside it. The tile is taken on the
    /// side of the globe the block was built on, so one across the antimeridian is near.
    static func kmToTile(from point: (lat: Double, lon: Double), x: Int, y: Int, zoom: Int,
                         centreX: Int) -> Double
    {
        let n = 1 << zoom
        var dx = x - centreX
        if dx > n / 2 { dx -= n } else if dx < -n / 2 { dx += n }
        let west = Double(centreX + dx) / Double(n) * 360.0 - 180.0
        let east = Double(centreX + dx + 1) / Double(n) * 360.0 - 180.0
        let north = TileMath.rowLat(Double(y), z: zoom)
        let south = TileMath.rowLat(Double(y + 1), z: zoom)
        let box = GeoShape.polygons([GeoPolygon(shell: [
            GeoPoint(x: west, y: south), GeoPoint(x: east, y: south), GeoPoint(x: east, y: north),
            GeoPoint(x: west, y: north), GeoPoint(x: west, y: south),
        ])])
        return km(from: GeoPoint(x: point.lon, y: point.lat), to: box) ?? 0
    }
}
