import Foundation
import Testing
@testable import WanderGeo
@testable import WanderModel

/// Real tiles, compared with what the Python package and GEOS make of them
/// (`Tools/real-tiles.py`). The fixtures hold tiles that tests drew; these are another
/// encoder's, with hundreds of features and polygons clipped at a buffer.
///
/// Opt-in: `WANDERFILL_REAL_TILES` names a directory of `<layer>_<z>_<x>_<y>.pbf` and the
/// `expected.json` that tool wrote. The tiles are NomadMania's and are not committed, so
/// without the directory this is skipped.
let realTiles = ProcessInfo.processInfo.environment["WANDERFILL_REAL_TILES"]

@Test(.enabled(if: realTiles != nil, "set WANDERFILL_REAL_TILES to a directory of tiles"))
func realTilesAreReadAsPythonReadsThem() throws {
    let folder = realTiles!
    guard case .object(let expected) = try JSONParser.parse(
        [UInt8](try Data(contentsOf: URL(fileURLWithPath: folder + "/expected.json"))))
    else { Issue.record("no expected.json"); return }
    #expect(expected.count > 0)
    func num(_ v: JSONValue?) -> Double {
        switch v {
        case .double(let d)?: return d
        case .int(let n)?: return Double(n)
        default: return .nan
        }
    }
    func near(_ a: Double, _ b: Double) -> Bool {
        a == b || abs(a - b) <= 1e-9 * max(1, abs(a), abs(b))
    }
    for entry in expected.entries {
        let name = Py.text(entry.key)
        guard case .object(let want) = entry.value, case .int(let z)? = want["z"],
              case .int(let x)? = want["x"], case .int(let y)? = want["y"] else { continue }
        let raw = [UInt8](try Data(contentsOf: URL(fileURLWithPath: "\(folder)/\(name)")))
        guard let bytes = TileReader.read(.response(status: 200, body: raw)),
              let tile = MVT.parse(bytes) else { Issue.record("\(name): not a tile"); continue }

        // The decoded tile, by the digest of `json.dumps` of it.
        let dumped = try JSONWriter.encode(tile.json, JSONDialect())
        #expect(.string(JSONString(Digest.sha256Hex(dumped))) == want["tile_sha256"], "\(name): decoded")

        let shapes = tile.shapes(x: x, y: y, z: z)
        #expect(.int(shapes.count) == want["features"], "\(name): \(shapes.count) features")
        guard case .array(let boxes)? = want["bounds"], case .array(let points)? = want["points"]
        else { continue }
        for (shape, box) in zip(shapes, boxes) {
            guard case .array(let b) = box, let mine = shape.shape.bounds else { continue }
            #expect(near(mine.west, num(b[0])) && near(mine.south, num(b[1]))
                    && near(mine.east, num(b[2])) && near(mine.north, num(b[3])), "\(name): bounds")
        }
        var wrong = 0
        for point in points {
            guard case .object(let p) = point, case .array(let covering)? = p["covering"] else { continue }
            let at = GeoPoint(x: num(p["lon"]), y: num(p["lat"]))
            let mine = shapes.indices.filter { shapes[$0].shape.covers(at) }
            let distances = shapes.map { $0.shape.distance(to: at) }.filter { !$0.isNaN }
            let nearest = distances.min() ?? .nan
            if mine.map(JSONValue.int) != covering { wrong += 1 }
            if p["nearest"] != .null, !near(nearest, num(p["nearest"])) { wrong += 1 }
        }
        #expect(wrong == 0, "\(name): \(wrong) of \(points.count) points placed otherwise than GEOS places them")

        if case .array(let series)? = want["series"] {
            let mine = try tile.seriesPoints(x: x, y: y, z: z)
            #expect(mine.count == series.count, "\(name): series objects")
            for (m, s) in zip(mine, series) {
                guard case .array(let row) = s else { continue }
                #expect(.int(m.id) == row[0] && .int(m.seriesID) == row[1]
                        && .string(JSONString(m.name)) == row[2]
                        && near(m.lat, num(row[3])) && near(m.lon, num(row[4])), "\(name): \(m)")
            }
        }
    }
}

/// One tile from the real server through `URLSession` and the reader's cache. Opt-in
/// (`WANDERFILL_LIVE_TILES=1`): the suite never touches the network by itself. A tile
/// request discloses a place, so this asks for one over open sea and land that no test
/// account has anything to do with.
@Test(.enabled(if: ProcessInfo.processInfo.environment["WANDERFILL_LIVE_TILES"] == "1",
               "set WANDERFILL_LIVE_TILES=1 to fetch one public tile"))
func aRealTileIsFetchedKeptAndReadFromDiskTheSecondTime() async throws {
    let root = NSTemporaryDirectory() + "wanderfill-live-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: root) }
    let key = TileKey("regions", 5, 17, 10)
    let reader = TileReader(cacheDirectory: root)
    let first = await reader.shapes(key)
    #expect(!first.failed && first.shapes.count > 5, "\(first.shapes.count) features")
    #expect(FileManager.default.fileExists(atPath: "\(root)/regions/5/17/10.pbf"))
    // A second reader, with a wire that answers nothing: the tile is on disk.
    struct Dead: TileWire { func get(_ key: TileKey) async -> TileAnswer { .failed } }
    let again = await TileReader(cacheDirectory: root, wire: Dead()).shapes(key)
    #expect(!again.failed && again.shapes == first.shapes)
    // And off the grid there is no tile, and no failure.
    let off = await reader.shapes(TileKey("regions", 5, 32, 10))
    #expect(off.shapes.isEmpty && !off.failed)
}
