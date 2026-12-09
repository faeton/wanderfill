import Foundation
import Testing
import WanderModel
@testable import WanderGeo

/// A map drawn in boxes of degrees: each tile gets the part of every box that lies in it,
/// as a tile server clips a region to its tiles. Some tiles can be made not to arrive.
private struct BoxMap: TileSource {
    struct Box {
        let id: Int
        let west: Double, south: Double, east: Double, north: Double
    }

    var boxes: [Box]
    var failing: Set<TileXY> = []
    let asked = Asked()

    final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var keys: [TileKey] = []
        func add(_ key: TileKey) { lock.withLock { keys.append(key) } }
        var all: [TileKey] { lock.withLock { keys } }
    }

    func shapes(_ key: TileKey) async -> (shapes: [TileShape], failed: Bool) {
        asked.add(key)
        if failing.contains(TileXY(x: key.x, y: key.y)) { return ([], true) }
        let b = TileMath.bounds(x: key.x, y: key.y, z: key.z)
        var out: [TileShape] = []
        for box in boxes {
            let (w, e) = (max(box.west, b.west), min(box.east, b.east))
            let (s, n) = (max(box.south, b.south), min(box.north, b.north))
            guard w < e, s < n else { continue }
            out.append(TileShape(properties: JSONObject([("id", .int(box.id))]),
                                 shape: .polygons([GeoPolygon(shell: [
                                     GeoPoint(x: w, y: s), GeoPoint(x: e, y: s), GeoPoint(x: e, y: n),
                                     GeoPoint(x: w, y: n), GeoPoint(x: w, y: s),
                                 ])])))
        }
        return (out, false)
    }
}

private struct Place: PlacedObject, Equatable {
    let id: Int
    let seriesID: Int
    let lat: Double
    let lon: Double
}

// Region 1 is a box about three z9 tiles wide and two high; region 2 lies east of it and
// shares its border; region 3 is far away.
private let world = BoxMap(boxes: [
    .init(id: 1, west: 10.0, south: 50.0, east: 12.0, north: 51.0),
    .init(id: 2, west: 12.0, south: 50.0, east: 13.0, north: 51.0),
    .init(id: 3, west: 30.0, south: 10.0, east: 31.0, north: 11.0),
    .init(id: 99, west: 13.0, south: 50.0, east: 13.5, north: 51.0),
])

@Test func aRegionIsWalkedTileByTileFromAPointInsideIt() async throws {
    let world = BoxMap(boxes: world.boxes)  // its own count of what was asked
    let walk = try await RegionGeometry.walk(RegionID(raw: 1), from: (50.5, 11.0), tiles: world)
    #expect(walk.found && walk.complete)
    let expected = Set((270...273).flatMap { x in (171...173).map { TileXY(x: x, y: $0) } }.filter { t in
        let b = TileMath.bounds(x: t.x, y: t.y, z: 9)
        return b.west < 12.0 && b.east > 10.0 && b.south < 51.0 && b.north > 50.0
    })
    #expect(Set(walk.tiles) == expected && walk.tiles.count == expected.count, "\(walk.tiles)")
    #expect(walk.west == 10.0 && walk.east == 12.0 && walk.south == 50.0 && walk.north == 51.0)
    // Only the tiles of the region and the ring around them were asked for.
    #expect(world.asked.all.count <= expected.count * 9)
}

@Test func aPointOutsideTheRegionFindsNothingOfItAndSaysSo() async throws {
    let walk = try await RegionGeometry.walk(RegionID(raw: 1), from: (10.5, 30.5), tiles: world)
    #expect(!walk.found && !walk.complete && walk.west == nil)
    let inside = try await RegionGeometry.objects(
        [Place(id: 1, seriesID: 1, lat: 50.5, lon: 11.0)], in: walk, tiles: world)
    #expect(inside.inside.isEmpty && !inside.complete)
}

@Test func theObjectsInsideARegionAreTheOnesItsTilesCover() async throws {
    let objects = [
        Place(id: 1, seriesID: 22, lat: 50.5, lon: 11.0),    // in the middle
        Place(id: 2, seriesID: 22, lat: 50.5, lon: 12.5),    // in region 2
        Place(id: 3, seriesID: 1, lat: 50.0, lon: 10.0),     // on the corner: the border counts
        Place(id: 4, seriesID: 1, lat: 51.2, lon: 11.0),     // north of it
        Place(id: 5, seriesID: 5, lat: 10.5, lon: 30.5),     // far away, in region 3
        Place(id: 6, seriesID: 5, lat: 50.9, lon: 11.9),     // in the last tile
        Place(id: 7, seriesID: 5, lat: 50.5, lon: 12.0),     // on the border the two share
    ]
    let world = BoxMap(boxes: world.boxes)
    let walk = try await RegionGeometry.walk(RegionID(raw: 1), from: (50.5, 11.0), tiles: world)
    let before = world.asked.all.count
    let found = try await RegionGeometry.objects(objects, in: walk, tiles: world)
    #expect(found.inside.map(\.id) == [1, 3, 6, 7], "in the order given")
    #expect(found.notRead.isEmpty && found.complete)
    let again = Set(world.asked.all.dropFirst(before).map { TileXY(x: $0.x, y: $0.y) })
    #expect(again.isSubset(of: Set(walk.tiles)), "no tile the walk had not fetched")
    // The same object is inside its neighbour too: a border belongs to both.
    let east = try await RegionGeometry.walk(RegionID(raw: 2), from: (50.5, 12.5), tiles: world)
    #expect(try await RegionGeometry.objects(objects, in: east, tiles: world).inside.map(\.id) == [2, 7])
}

/// R8: an object in a tile that did not arrive is not known to be inside or outside.
@Test func anObjectInATileThatDidNotArriveIsNotReadAndTheListIsNotComplete() async throws {
    var map = world
    let lost = TileMath.tile(lat: 50.9, lon: 11.9, z: 9)
    map.failing = [TileXY(x: lost.x, y: lost.y)]
    let walk = try await RegionGeometry.walk(RegionID(raw: 1), from: (50.5, 10.2), tiles: map)
    #expect(walk.found && !walk.complete)
    #expect(walk.unread.contains(TileKey("regions", 9, lost.x, lost.y)))
    let found = try await RegionGeometry.objects([
        Place(id: 1, seriesID: 22, lat: 50.5, lon: 10.2),
        Place(id: 6, seriesID: 5, lat: 50.9, lon: 11.9),
    ], in: walk, tiles: map)
    #expect(found.inside.map(\.id) == [1])
    #expect(found.notRead.map(\.id) == [6] && !found.complete)
}

/// A tile the walk read and a second read lost (out of memory, not kept on disk) leaves
/// its objects not read, never outside.
@Test func anObjectWhoseTileIsLostOnTheSecondReadIsNotRead() async throws {
    struct SecondReadFails: TileSource {
        let map: BoxMap
        let lost: TileXY
        let reads = BoxMap.Asked()
        func shapes(_ key: TileKey) async -> (shapes: [TileShape], failed: Bool) {
            reads.add(key)
            let xy = TileXY(x: key.x, y: key.y)
            if xy == lost, reads.all.filter({ TileXY(x: $0.x, y: $0.y) == xy }).count > 1 {
                return ([], true)
            }
            return await map.shapes(key)
        }
    }
    let t = TileMath.tile(lat: 50.9, lon: 11.9, z: 9)
    let tiles = SecondReadFails(map: BoxMap(boxes: world.boxes), lost: TileXY(x: t.x, y: t.y))
    let walk = try await RegionGeometry.walk(RegionID(raw: 1), from: (50.5, 11.0), tiles: tiles)
    #expect(walk.found && walk.complete)
    let found = try await RegionGeometry.objects([
        Place(id: 1, seriesID: 22, lat: 50.5, lon: 11.0),
        Place(id: 6, seriesID: 5, lat: 50.9, lon: 11.9),
    ], in: walk, tiles: tiles)
    #expect(found.inside.map(\.id) == [1])
    #expect(found.notRead.map(\.id) == [6] && !found.complete)
}

@Test func aWalkIsCutAtItsLimitAndSaysSo() async throws {
    let walk = try await RegionGeometry.walk(RegionID(raw: 1), from: (50.5, 11.0), tiles: world,
                                            maxTiles: 3)
    #expect(walk.tiles.count == 3 && walk.truncated && !walk.complete)
}

@Test func aRegionAcrossTheAntimeridianIsWalkedRoundTheEdgeOfTheGrid() async throws {
    let map = BoxMap(boxes: [
        .init(id: 7, west: 179.0, south: -17.0, east: 180.0, north: -16.0),
        .init(id: 7, west: -180.0, south: -17.0, east: -179.0, north: -16.0),
    ])
    let walk = try await RegionGeometry.walk(RegionID(raw: 7), from: (-16.5, 179.5), tiles: map)
    let xs = Set(walk.tiles.map(\.x))
    #expect(xs.contains(511) && xs.contains(0), "\(xs)")
    #expect(walk.complete)
}

// -- nearest not visited ----------------------------------------------------------------------

private let all: Set<RegionID> = [RegionID(raw: 1), RegionID(raw: 2), RegionID(raw: 3)]

@Test func theNearestRegionsNotVisitedAreListedByDistanceAndNothingElse() async throws {
    let near = try await RegionGeometry.nearestNotVisited(
        from: (50.5, 11.0), visited: [], catalogue: all, tiles: world)
    #expect(near.regions.map(\.id.raw) == [1, 2], "\(near)")
    #expect(near.regions[0].km == 0, "the region the point is in")
    // One degree of longitude at 50.5 N is 70.7 km.
    #expect(abs(near.regions[1].km - 70.7) < 0.5, "\(near.regions[1].km)")
    #expect(near.unknownIDs == [99], "drawn, and not in the catalogue: not listed")
    #expect(near.unread.isEmpty && near.provenKm > 70.7)
    #expect(!near.regions.contains { $0.id.raw == 3 }, "past what was looked at")
}

@Test func aVisitedRegionIsNotListed() async throws {
    let near = try await RegionGeometry.nearestNotVisited(
        from: (50.5, 11.0), visited: [RegionID(raw: 1)], catalogue: all, tiles: world)
    #expect(near.regions.map(\.id.raw) == [2])
}

@Test func theListStopsAtItsLimitWithoutLookingFurther() async throws {
    let map = BoxMap(boxes: world.boxes)
    let near = try await RegionGeometry.nearestNotVisited(
        from: (50.5, 11.0), visited: [], catalogue: all, tiles: map, limit: 1)
    #expect(near.regions.map(\.id.raw) == [1])
    #expect(map.asked.all.count == 1, "the point's own tile was enough")
}

/// R8: past a tile that did not arrive nothing is vouched for. A region nearer than that
/// tile is still listed; one farther is not, for the missing tile may hold a nearer one.
@Test func aTileThatDidNotArriveShortensWhatTheListVouchesFor() async throws {
    var map = BoxMap(boxes: world.boxes)
    let own = TileMath.tile(lat: 50.5, lon: 11.0, z: 6)
    // The tile to the east, whose edge is a quarter of a degree from the point.
    map.failing = [TileXY(x: own.x + 1, y: own.y)]
    let near = try await RegionGeometry.nearestNotVisited(
        from: (50.5, 11.0), visited: [], catalogue: all, tiles: map)
    let east = TileMath.bounds(x: own.x, y: own.y, z: 6).east
    #expect(near.unread == [TileKey("regions", 6, own.x + 1, own.y)])
    #expect(abs(near.provenKm - (east - 11.0) * 70.7) < 0.5, "\(near.provenKm)")
    #expect(near.regions.map(\.id.raw) == [1], "region 2, 70 km off, is past the missing tile's edge")

    // A missing tile farther off than a region does not hide that region.
    map.failing = [TileXY(x: own.x - 1, y: own.y)]
    let west = try await RegionGeometry.nearestNotVisited(
        from: (50.5, 11.0), visited: [], catalogue: all, tiles: map)
    #expect(west.regions.map(\.id.raw) == [1, 2] && west.provenKm > 300, "\(west)")

    map.failing = [TileXY(x: own.x, y: own.y)]
    let none = try await RegionGeometry.nearestNotVisited(
        from: (50.5, 11.0), visited: [], catalogue: all, tiles: map)
    #expect(none.regions.isEmpty && none.provenKm == 0, "the point's own tile: nothing is known")
}

@Test func distancesAreKilometresOnTheGlobe() {
    let box = GeoShape.polygons([GeoPolygon(shell: [
        GeoPoint(x: 10, y: 60), GeoPoint(x: 11, y: 60), GeoPoint(x: 11, y: 61), GeoPoint(x: 10, y: 61),
        GeoPoint(x: 10, y: 60),
    ])])
    #expect(RegionGeometry.km(from: GeoPoint(x: 10.5, y: 60.5), to: box) == 0)
    let south = RegionGeometry.km(from: GeoPoint(x: 10.5, y: 59), to: box)!
    #expect(abs(south - 111.2) < 0.2, "\(south)")
    // A degree of longitude at 60 N is half one at the equator.
    let west = RegionGeometry.km(from: GeoPoint(x: 9, y: 60.5), to: box)!
    #expect(abs(west - 54.8) < 0.5, "\(west)")
    // The short way round the antimeridian.
    let far = GeoShape.points([GeoPoint(x: -179.5, y: 0)])
    let across = RegionGeometry.km(from: GeoPoint(x: 179.5, y: 0), to: far)!
    #expect(abs(across - 111.2) < 0.2, "\(across)")
    #expect(RegionGeometry.km(from: GeoPoint(x: 0, y: 0), to: .polygons([])) == nil)
}
