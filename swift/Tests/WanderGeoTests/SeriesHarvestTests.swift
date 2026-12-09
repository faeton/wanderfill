import Foundation
import SwiftProtobuf
import Testing
@testable import WanderGeo

/// A `series2` server over a list of objects, as the real one answers: each tile holds the
/// objects inside it and the ones just past its edges, an area with none is a 204, and
/// below `completeFrom` it may leave objects out.
final class SeriesWorld: TileWire, @unchecked Sendable {
    struct Thing: Sendable {
        let id: Int, series: Int
        /// Where it is, in parts of the whole map from its north-west corner.
        let u: Double, v: Double
        /// The coarsest zoom that still shows it.
        var from = 0
    }

    static let extent = 4096
    static let buffer = 80

    let things: [Thing]
    private let lock = NSLock()
    private var asked: [TileKey] = []
    private var refusals: [TileKey: Int]

    /// `refuse`: how many times a tile answers 500 before it answers.
    init(_ things: [Thing], refuse: [TileKey: Int] = [:]) {
        self.things = things
        refusals = refuse
    }

    var requests: [TileKey] { lock.withLock { asked } }

    func get(_ key: TileKey) async -> TileAnswer {
        let refused: Bool = lock.withLock {
            asked.append(key)
            guard let left = refusals[key], left > 0 else { return false }
            refusals[key] = left - 1
            return true
        }
        if refused { return .response(status: 500, body: Array("busy".utf8)) }

        var layer = VectorTile_tile.layer()
        layer.name = "series"
        layer.version = 2
        layer.extent = UInt32(Self.extent)
        layer.keys = ["id", "series_id", "name"]
        let side = Double(1 << key.z) * Double(Self.extent)
        for thing in things where thing.from <= key.z {
            // Both ways round the antimeridian: the map goes on past its edge.
            for turn in [-1.0, 0.0, 1.0] {
                let px = Int(((thing.u + turn) * side).rounded()) - key.x * Self.extent
                let py = Int((thing.v * side).rounded()) - key.y * Self.extent
                let inside = -Self.buffer...(Self.extent + Self.buffer)
                guard inside.contains(px), inside.contains(py) else { continue }
                var feature = VectorTile_tile.feature()
                feature.type = .point
                feature.geometry = [9, Self.zigzag(px), Self.zigzag(py)]
                for (k, value) in [thing.id, thing.series].enumerated() {
                    var v = VectorTile_tile.value()
                    v.intValue = Int64(value)
                    feature.tags += [UInt32(k), UInt32(layer.values.count)]
                    layer.values.append(v)
                }
                var name = VectorTile_tile.value()
                name.stringValue = "object \(thing.id)"
                feature.tags += [2, UInt32(layer.values.count)]
                layer.values.append(name)
                layer.features.append(feature)
            }
        }
        if layer.features.isEmpty { return .response(status: 204, body: []) }
        var tile = VectorTile_tile()
        tile.layers = [layer]
        guard let bytes: [UInt8] = try? tile.serializedBytes() else { return .failed }
        return .response(status: 200, body: bytes)
    }

    static func zigzag(_ n: Int) -> UInt32 { UInt32(truncatingIfNeeded: (n << 1) ^ (n >> 63)) }

    /// A harvest of this world, through a reader with a cache of its own.
    func harvest(guide: Int = 2, zoom: Int = 5) async throws -> SeriesHarvest {
        let root = NSTemporaryDirectory() + "wanderfill-harvest-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        return try await SeriesHarvest.run(reader: TileReader(cacheDirectory: root, wire: self),
                                           guideZoom: guide, zoom: zoom)
    }
}

/// The middle of fine tile (x, y) at z5, in parts of the map.
private func middle(_ x: Int, _ y: Int, dx: Double = 0.5, dy: Double = 0.5) -> (Double, Double) {
    ((Double(x) + dx) / 32, (Double(y) + dy) / 32)
}

private func thing(_ id: Int, _ series: Int, _ at: (Double, Double), from: Int = 0) -> SeriesWorld.Thing {
    SeriesWorld.Thing(id: id, series: series, u: at.0, v: at.1, from: from)
}

/// The guide zoom is read whole, and the fine zoom only where the guide shows an object:
/// three objects in two fine tiles cost the 16 guide tiles and those two.
@Test func aHarvestReadsTheGuideWholeAndTheFineZoomOnlyWhereItShowsObjects() async throws {
    let world = SeriesWorld([thing(7, 22, middle(17, 10)), thing(9, 1, middle(17, 10, dx: 0.25)),
                             thing(3, 22, middle(4, 20))])
    let h = try await world.harvest()
    #expect(h.complete && h.failed.isEmpty && h.notAtGuide.isEmpty && h.notFound.isEmpty)
    #expect(h.objects.map(\.id) == [9, 3, 7], "by series, then by id")
    #expect(h.objects.map(\.seriesID) == [1, 22, 22])
    #expect(h.guide == .init(zoom: 2, read: 16, withObjects: 2, failed: []))
    #expect(h.fine == .init(zoom: 5, read: 2, withObjects: 2, failed: []))
    #expect(h.tilesRead == 18)
    let fine = world.requests.filter { $0.z == 5 }.map { [$0.x, $0.y] }.sorted { $0[0] < $1[0] }
    #expect(fine == [[4, 20], [17, 10]] && world.requests.count == 18)

    // Where they are comes from the fine tile: within its one unit of the truth.
    let seven = try #require(h.objects.last)
    let b = TileMath.bounds(x: 17, y: 10, z: 5)
    #expect(abs(seven.lon - (b.west + b.east) / 2) < 0.003)
    #expect(abs(seven.lat - TileMath.rowLat(10.5, z: 5)) < 0.003)
}

/// The same harvest as a file, and the file back.
@Test func theFileHoldsWhatWasHarvestedAndItsDate() async throws {
    let world = SeriesWorld([thing(300, 22, middle(17, 10)), thing(5, 22, middle(3, 3)),
                             thing(1, 1, middle(30, 30))])
    let h = try await world.harvest()
    let file = try SeriesObjects(made: "2026-12-09", zoom: h.fine.zoom, tilesRead: h.tilesRead,
                                 objects: h.objects)
    let bytes = file.encoded()
    let back = try SeriesObjects(decoding: bytes)
    #expect(back == file && back.made == "2026-12-09" && back.zoom == 5 && back.tilesRead == 19)
    #expect(back.counts == [1: 1, 22: 2])
    #expect(back.encoded() == bytes)
}

/// The bytes, written out once by hand: what another reader of the file has to expect.
@Test func theBytesOfASmallFile() throws {
    let file = try SeriesObjects(made: "2026-12-09", zoom: 9, tilesRead: 300, objects: [
        .init(id: 200, seriesID: 22, latE7: -1, lonE7: 1_800_000_000),
        .init(id: 7, seriesID: 22, latE7: 419_000_000, lonE7: 125_000_000),
        .init(id: 3, seriesID: 1, latE7: 0, lonE7: -256),
    ])
    let want: [UInt8] = Array("WFSO".utf8) + [1] + Array("2026-12-09".utf8) + [9]
        + [0xAC, 0x02]  // 300 tiles
        + [2]  // two series
        + [1, 1, 3, 0, 0, 0, 0, 0x00, 0xFF, 0xFF, 0xFF]
        + [22, 2, 7, 0xC0, 0x6E, 0xF9, 0x18, 0x40, 0x59, 0x73, 0x07]
        + [0xC1, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0xD2, 0x49, 0x6B]
    #expect(file.encoded() == want)
    #expect(file.objects.map(\.id) == [3, 7, 200])
    #expect(try SeriesObjects(decoding: want) == file)
    #expect(file.objects[1].lat == 41.9 && file.objects[1].lon == 12.5)
    #expect(SeriesObjects.Object(id: 1, seriesID: 1, lat: 41.90000004, lon: -12.5)?.latE7 == 419_000_000)
    #expect(SeriesObjects.Object(id: 1, seriesID: 1, lat: 91, lon: 0) == nil)
    #expect(SeriesObjects.Object(id: 1, seriesID: 1, lat: .nan, lon: 0) == nil)
}

/// A file cut short, or with something after its end, is no file: read as fewer objects,
/// it would be groups with the wrong totals.
@Test func whatIsNotExactlyOneFileIsRefused() throws {
    let good = try SeriesObjects(made: "2026-12-09", zoom: 9, tilesRead: 1, objects: [
        .init(id: 7, seriesID: 22, latE7: 1, lonE7: 2), .init(id: 9, seriesID: 22, latE7: 3, lonE7: 4),
    ]).encoded()
    for cut in 0..<good.count {
        #expect(throws: GeoError.self, "cut at \(cut)") {
            try SeriesObjects(decoding: Array(good[..<cut]))
        }
    }
    #expect(throws: GeoError.self) { try SeriesObjects(decoding: good + [0]) }
    var other = good
    other[0] = 0x58
    #expect(throws: GeoError("not a series objects file")) { try SeriesObjects(decoding: other) }
    other = good
    other[4] = 2
    #expect(throws: GeoError.self) { try SeriesObjects(decoding: other) }
    other = good
    other[9] = 0x2F  // the date's dash
    #expect(throws: GeoError.self) { try SeriesObjects(decoding: other) }
    // An object count the file cannot hold is refused before anything is reserved for it.
    let huge: [UInt8] = Array("WFSO".utf8) + [1] + Array("2026-12-09".utf8)
        + [9, 1, 1, 22, 0xFF, 0xFF, 0xFF, 0xFF, 0x07]
    #expect(throws: GeoError.self) { try SeriesObjects(decoding: huge) }

    #expect(throws: GeoError.self) {
        try SeriesObjects(made: "9 December", zoom: 9, tilesRead: 1, objects: [])
    }
    #expect(throws: GeoError("object 7 is in series 22 twice")) {
        try SeriesObjects(made: "2026-12-09", zoom: 9, tilesRead: 1, objects: [
            .init(id: 7, seriesID: 22, latE7: 1, lonE7: 2), .init(id: 7, seriesID: 22, latE7: 3, lonE7: 4),
        ])
    }
    // One id in two series is two objects.
    #expect(try SeriesObjects(made: "2026-12-09", zoom: 9, tilesRead: 1, objects: [
        .init(id: 7, seriesID: 22, latE7: 1, lonE7: 2), .init(id: 7, seriesID: 1, latE7: 1, lonE7: 2),
    ]).objects.count == 2)
}

/// R8: a tile that got no answer is not an empty tile. It is named, and the harvest is not
/// complete. One that answers the second time is read.
@Test func aTileThatDidNotArriveIsNamedAndNotTakenForEmpty() async throws {
    let lost = TileKey("series2", 5, 17, 10), late = TileKey("series2", 5, 4, 20)
    let world = SeriesWorld([thing(7, 22, middle(17, 10)), thing(3, 22, middle(4, 20))],
                            refuse: [lost: 9, late: 1])
    let h = try await world.harvest()
    #expect(!h.complete)
    #expect(h.failed == [lost] && h.fine.failed == [lost] && h.guide.failed.isEmpty)
    #expect(h.objects.map(\.id) == [3], "the tile that answered the second time is in")
    #expect(h.notFound == [7], "and the object of the lost tile is known to be missing")
    #expect(world.requests.filter { $0 == lost }.count == 2, "two tries, as the reader allows")

    let guide = TileKey("series2", 2, 0, 0)
    let blind = SeriesWorld([thing(7, 22, middle(17, 10))], refuse: [guide: 9])
    let g = try await blind.harvest()
    #expect(!g.complete && g.guide.failed == [guide] && g.objects.map(\.id) == [7])
}

/// The guide zoom is believed to show every object, and that is checked on each harvest:
/// an object the fine zoom shows and the guide did not means the guide is thinned, and an
/// area it showed as empty may hold objects. Here 8 is beside 7 and found with it; 5 is
/// alone in its tile, and nothing ever looked there.
@Test func aGuideThatLeavesObjectsOutIsFoundOut() async throws {
    let world = SeriesWorld([thing(7, 22, middle(17, 10)), thing(8, 22, middle(17, 10, dx: 0.7), from: 3),
                             thing(5, 1, middle(25, 3), from: 3)])
    let h = try await world.harvest()
    #expect(h.notAtGuide == [8] && !h.complete)
    #expect(h.objects.map(\.id) == [7, 8], "5 was never seen: this is what incomplete means")
    #expect(h.failed.isEmpty && h.notFound.isEmpty)
}

/// An object on the edge of a fine tile, which the guide can place only to one of its own
/// units, is found whichever side it is on, and once.
@Test func anObjectOnATilesEdgeIsFoundOnce() async throws {
    // Three fine units inside tile (17, 10), at its west edge: the guide rounds that onto
    // the edge itself, which belongs to the tile it is the west edge of.
    let west = SeriesWorld([thing(7, 22, middle(17, 10, dx: 3.0 / 4096))])
    var h = try await west.harvest()
    #expect(h.complete && h.objects.map(\.id) == [7])
    #expect(Set(west.requests.filter { $0.z == 5 }.map(\.x)) == [16, 17], "the tile beside is read too")

    // Three units inside the tile to the west instead: the same rounding, the other home.
    let east = SeriesWorld([thing(7, 22, middle(16, 10, dx: 1 - 3.0 / 4096))])
    h = try await east.harvest()
    #expect(h.complete && h.objects.map(\.id) == [7])
    let lon = try #require(h.objects.first?.lon)
    #expect(lon < TileMath.bounds(x: 17, y: 10, z: 5).west)

    // On a corner of four fine tiles, and in the last column before the antimeridian,
    // which the first column's tiles show past their west edge.
    let corner = SeriesWorld([thing(1, 1, middle(8, 8, dx: 0, dy: 0)),
                              thing(2, 1, middle(31, 12, dx: 0.999))])
    h = try await corner.harvest()
    #expect(h.complete && h.objects.map(\.id) == [1, 2])
    #expect(h.objects.allSatisfy { abs($0.lon) <= 180 })
    #expect(h.objects[1].lon > 179.9)
}

/// The tile an object belongs to, from any tile that shows it.
@Test func theHomeTileOfAFeature() {
    func feature(_ x: Int, _ y: Int) -> MVTTile.SeriesFeature {
        .init(id: 1, seriesID: 1, name: "", x: x, y: y, extent: 4096)
    }
    func homes(_ f: MVTTile.SeriesFeature, _ tile: TileKey, _ zoom: Int, margin: Double = 0) -> [[Int]] {
        SeriesHarvest.tiles(of: f, in: tile, at: zoom, margin: margin).map { [$0.x, $0.y] }
    }
    let tile = TileKey("series2", 6, 10, 20)
    // `y` counts up from the south edge: 4096 is the north edge, row 20 * 8.
    #expect(homes(feature(0, 4096), tile, 9) == [[80, 160]])
    #expect(homes(feature(4095, 1), tile, 9) == [[87, 167]])
    #expect(homes(feature(4096, 0), tile, 9) == [[88, 168]], "the east and south edges are the next tile's")
    #expect(homes(feature(-1, 4097), tile, 9) == [[79, 159]])
    #expect(homes(feature(600, 3000), tile, 6) == [[10, 20]])
    #expect(Set(homes(feature(512, 3584), tile, 9, margin: 1)) == [[80, 160], [81, 160], [80, 161], [81, 161]])
    #expect(homes(feature(300, 3800), tile, 9, margin: 1) == [[80, 160]])
    // Past the antimeridian the columns go round; past a pole there is no tile.
    #expect(homes(feature(-5, 100), TileKey("series2", 9, 0, 7), 9) == [[511, 7]])
    #expect(homes(feature(4100, 100), TileKey("series2", 9, 511, 7), 9) == [[0, 7]])
    #expect(homes(feature(100, 4100), TileKey("series2", 9, 3, 0), 9) == [])
}

/// A series object's id that is not a number ends the harvest: it is not left out.
@Test func anObjectWithNoUsableIdEndsTheHarvest() async throws {
    struct Odd: TileWire {
        func get(_ key: TileKey) async -> TileAnswer {
            guard key.z == 2, key.x == 1, key.y == 1 else { return .response(status: 204, body: []) }
            var layer = VectorTile_tile.layer()
            layer.name = "series"
            layer.version = 2
            layer.extent = 4096
            layer.keys = ["id"]
            var v = VectorTile_tile.value()
            v.stringValue = "seven"
            layer.values = [v]
            var f = VectorTile_tile.feature()
            f.type = .point
            f.geometry = [9, 20, 20]
            f.tags = [0, 0]
            layer.features = [f]
            var tile = VectorTile_tile()
            tile.layers = [layer]
            let bytes: [UInt8] = (try? tile.serializedBytes()) ?? []
            return .response(status: 200, body: bytes)
        }
    }
    let root = NSTemporaryDirectory() + "wanderfill-harvest-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: root) }
    await #expect(throws: GeoError("a series object whose id is not a number")) {
        try await SeriesHarvest.run(reader: TileReader(cacheDirectory: root, wire: Odd()),
                                    guideZoom: 2, zoom: 5)
    }
}
