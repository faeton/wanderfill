import Foundation
import Testing
@testable import WanderGeo
@testable import WanderModel

/// Phase 2's tile and resolver fixtures (docs/swift-rebuild.md, sections 7 and 10): what
/// `geo/tiles.py` and `geo/resolve.py` do with the bytes and the answers the Python tests
/// gave them, done again in Swift.
///
/// Floats are compared exactly on Linux, where the fixtures were recorded: Python and
/// Swift call the same C library there. On another system `tan`, `log`, `sinh`, `atan`
/// and `pow` may round the last bit otherwise, and a distance to a polygon is GEOS's
/// arithmetic against ours, so those are compared to within a part in a million million.

func close(_ a: Double, _ b: Double, exact: Bool) -> Bool {
    if a == b || (a.isNaN && b.isNaN) { return true }
    #if os(Linux)
    if exact { return false }
    #endif
    return abs(a - b) <= 1e-12 * max(1.0, abs(a), abs(b))
}

func number(_ v: JSONValue?) -> Double? {
    switch v {
    case .double(let d): return d
    case .int(let n): return Double(n)
    default: return nil
    }
}

/// Equal JSON, with floats as `close` compares them.
func sameJSON(_ a: JSONValue, _ b: JSONValue, exact: Bool) -> Bool {
    switch (a, b) {
    case let (.array(x), .array(y)):
        return x.count == y.count && zip(x, y).allSatisfy { sameJSON($0, $1, exact: exact) }
    case let (.object(x), .object(y)):
        return x.count == y.count && x.entries.allSatisfy { e in
            y[e.key].map { sameJSON(e.value, $0, exact: exact) } ?? false
        }
    case (.double, _), (_, .double):
        guard let x = number(a), let y = number(b) else { return false }
        return close(x, y, exact: exact)
    default:
        return Py.eq(a, b)
    }
}

@Test func tileArithmetic() throws {
    var m = Mismatches("tile_math")
    for row in try rows("tile_math") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? "", a = array(input["args"])
        func d(_ i: Int) -> Double { number(a[i]) ?? .nan }
        func n(_ i: Int) -> Int { int(a[i]) ?? 0 }
        let got: JSONValue
        switch fn {
        case "deg2tile":
            let t = TileMath.tile(lat: d(0), lon: d(1), z: n(2))
            got = .array([.int(t.x), .int(t.y)])
        case "tile_bounds":
            let b = TileMath.bounds(x: n(0), y: n(1), z: n(2))
            got = .array([b.west, b.south, b.east, b.north].map(JSONValue.double))
        case "neighbourhood":
            let tiles = TileMath.neighbourhood(lat: d(0), lon: d(1), z: n(2), ring: n(3))
            got = .array(tiles.sorted { ($0.x, $0.y) < ($1.x, $1.y) }.map { .array([.int($0.x), .int($0.y)]) })
        case "haversine_km": got = .double(TileMath.haversineKm(d(0), d(1), d(2), d(3)))
        case "_row_lat": got = .double(TileMath.rowLat(d(0), z: n(1)))
        default:
            m.check(false, "no Swift counterpart of \(fn)")
            continue
        }
        guard let want = out["value"] else {
            m.check(false, "\(fn) \(Py.r(.array(a))): python raised \(text(out["error"]) ?? "?")")
            continue
        }
        m.check(sameJSON(got, want, exact: true),
                "\(fn) \(Py.r(.array(a)))\n swift  \(Py.repr(got))\n python \(Py.repr(want))")
    }
    m.report()
}

@Test func tilesDecoded() throws {
    var m = Mismatches("tile_parse")
    for row in try rows("tile_parse") {
        let bytes = b64(obj(row["in"])["bytes"])
        let want = obj(row["out"])["tile"] ?? .null
        let got = MVT.parse(bytes).map(\.json) ?? .null
        m.check(Py.eq(got, want), "\(String(decoding: bytes.prefix(40), as: UTF8.self))\n swift  "
                + "\(Py.repr(got))\n python \(Py.repr(want))")
    }
    m.report()
}

func tileAnswer(_ a: JSONValue) -> TileAnswer {
    let answer = obj(a)
    guard answer["error"] == nil, let status = int(answer["status"]) else { return .failed }
    return .response(status: status, body: b64(answer["body"]))
}

@Test func tileFetches() throws {
    var m = Mismatches("tile_fetch")
    for row in try rows("tile_fetch") {
        let answer = obj(row["in"])["answer"] ?? .null, out = obj(row["out"])
        let got = TileReader.read(tileAnswer(answer))
        let ok: Bool
        if out["failed"] != nil {
            ok = got == nil
        } else if out["absent"] != nil {
            ok = got == []
        } else {
            ok = got == b64(out["bytes"])
        }
        m.check(ok, "\(Py.r(answer)): \(got.map { "\($0.count) bytes" } ?? "failed"), "
                + "python \(Py.r(.object(out)))")
    }
    m.report()
}

/// The tile server of one step: its answers in turn.
final class ScriptedTiles: TileWire, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [TileAnswer] = []
    private(set) var tooMany = 0

    func set(_ next: [TileAnswer]) { lock.withLock { answers = next } }
    var left: Int { lock.withLock { answers.count } }

    func get(_ key: TileKey) async -> TileAnswer {
        lock.withLock {
            if answers.isEmpty {
                tooMany += 1
                return .failed
            }
            return answers.removeFirst()
        }
    }
}

func tileKey(_ v: JSONValue) -> TileKey {
    let k = array(v)
    return TileKey(text(k[0]) ?? "", int(k[1]) ?? 0, int(k[2]) ?? 0, int(k[3]) ?? 0)
}

/// Every load of one reader in turn: what was on disk, what the server said, and then the
/// bytes returned, `failed`, and what is on disk.
@Test func tileReaderLoads() async throws {
    var m = Mismatches("tile_reader")
    for row in try rows("tile_reader") {
        let steps = array(obj(row["in"])["steps"]), wanted = array(row["out"])
        let root = scratch()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let wire = ScriptedTiles()
        let reader = TileReader(cacheDirectory: root, wire: wire)
        for (n, (step, want)) in zip(steps, wanted).enumerated() {
            let step = obj(step), want = obj(want)
            let key = tileKey(step["key"] ?? .null)
            let path = "\(root)/\(key.layer)/\(key.z)/\(key.x)/\(key.y).pbf"
            if step["disk"] == .null {
                try? FileManager.default.removeItem(atPath: path)
            } else {
                try FileManager.default.createDirectory(
                    atPath: (path as NSString).deletingLastPathComponent,
                    withIntermediateDirectories: true)
                _ = FileManager.default.createFile(atPath: path, contents: Data(b64(step["disk"])))
            }
            wire.set(array(step["answers"]).map(tileAnswer))
            let loaded = await reader.load(key)
            let failed = await reader.failed
            let onDisk = FileManager.default.contents(atPath: path).map { [UInt8]($0) }
            let shown = "step \(n) \(key)"
            m.check(loaded.bytes == b64(want["bytes"]), "\(shown): \(loaded.bytes.count) bytes")
            m.check(.int(loaded.tile.layers.count) == want["layers"], "\(shown): layers")
            m.check(wire.left == 0 && wire.tooMany == 0,
                    "\(shown): \(wire.left) answers not asked for, \(wire.tooMany) asked too many")
            m.check(Set(array(want["failed"]).map(tileKey)) == failed,
                    "\(shown): failed \(failed.map(\.description).sorted())")
            m.check(onDisk == (want["disk"] == .null ? nil : b64(want["disk"])),
                    "\(shown): on disk \(onDisk.map { "\($0.count) bytes" } ?? "nothing")")
        }
    }
    m.report()
}

func pointJSON(_ p: GeoPoint) -> JSONValue { .array([.double(p.x), .double(p.y)]) }

/// A shape as `shapely.geometry.mapping` writes it.
func geoJSON(_ shape: GeoShape, single: Bool) -> JSONValue {
    func ring(_ r: [GeoPoint]) -> JSONValue { .array(r.map(pointJSON)) }
    func polygon(_ p: GeoPolygon) -> JSONValue { .array(([p.shell] + p.holes).map(ring)) }
    let (type, coordinates): (String, JSONValue)
    switch shape {
    case .points(let p):
        (type, coordinates) = single ? ("Point", pointJSON(p[0])) : ("MultiPoint", ring(p))
    case .lines(let l):
        (type, coordinates) = single ? ("LineString", ring(l[0])) : ("MultiLineString", .array(l.map(ring)))
    case .polygons(let p):
        (type, coordinates) = single ? ("Polygon", polygon(p[0])) : ("MultiPolygon", .array(p.map(polygon)))
    }
    return .object(JSONObject([("type", str(type)), ("coordinates", coordinates)]))
}

@Test func tileShapesInDegrees() throws {
    var m = Mismatches("tile_shapes")
    for row in try rows("tile_shapes") {
        let a = array(obj(row["in"])["args"])
        let (z, x, y) = (int(a[0]) ?? 0, int(a[1]) ?? 0, int(a[2]) ?? 0)
        guard let tile = MVT.parse(b64(a[3])) else {
            m.check(false, "not a tile")
            continue
        }
        let features = tile.layers.flatMap(\.features)
        let got: [JSONValue] = zip(tile.shapes(x: x, y: y, z: z), features).map { shape, feature in
            let single: Bool
            switch feature.geometry {
            case .point, .lineString, .polygon: single = true
            default: single = false
            }
            return .object(JSONObject([("properties", .object(shape.properties)),
                                       ("geometry", geoJSON(shape.shape, single: single))]))
        }
        m.check(sameJSON(.array(got), row["out"] ?? .null, exact: false),
                "\(z)/\(x)/\(y)\n swift  \(Py.repr(.array(got)))\n python \(Py.repr(row["out"] ?? .null))")
    }
    m.report()
}

@Test func seriesPointsOfATile() throws {
    var m = Mismatches("series_points")
    for row in try rows("series_points") {
        let input = obj(row["in"]), out = obj(row["out"])
        let (z, x, y) = (int(input["z"]) ?? 0, int(input["x"]) ?? 0, int(input["y"]) ?? 0)
        guard let tile = MVT.parse(b64(input["bytes"])) else {
            m.check(false, "not a tile")
            continue
        }
        do {
            let got: [JSONValue] = try tile.seriesPoints(x: x, y: y, z: z).map { p in
                .object(JSONObject([("id", .int(p.id)), ("series_id", .int(p.seriesID)),
                                    ("name", str(p.name)), ("lat", .double(p.lat)),
                                    ("lon", .double(p.lon))]))
            }
            m.check(out["value"].map { sameJSON(.array(got), $0, exact: true) } ?? false,
                    "\(z)/\(x)/\(y)\n swift  \(Py.repr(.array(got)))\n python \(Py.repr(.object(out)))")
        } catch {
            m.check(out["accidental"] == .bool(true), "\(error), python \(Py.r(.object(out)))")
        }
    }
    m.report()
}

/// The tiles a call was shown, each with whether it had failed, in the order shown.
actor ShownTiles: TileSource {
    private var shown: [TileKey: [(tile: Int, failed: Bool)]] = [:]
    private let tiles: [Int: MVTTile]
    private(set) var problems: [String] = []

    init(tiles: JSONObject, events: [JSONValue]) {
        var decoded: [Int: MVTTile] = [:]
        for e in tiles.entries {
            decoded[Int(Py.text(e.key)) ?? -1] = MVT.parse(b64(e.value)) ?? MVTTile(layers: [])
        }
        self.tiles = decoded
        for event in events {
            let e = array(event)
            shown[tileKey(.array(Array(e[0..<4]))), default: []]
                .append((int(e[4]) ?? -1, e[5] == .bool(true)))
        }
    }

    func shapes(_ key: TileKey) async -> (shapes: [TileShape], failed: Bool) {
        guard var queue = shown[key], !queue.isEmpty else {
            problems.append("asked for \(key), which Python was not")
            return ([], true)
        }
        let (n, failed) = queue.count > 1 ? queue.removeFirst() : queue[0]
        shown[key] = queue
        return ((tiles[n] ?? MVTTile(layers: [])).shapes(x: key.x, y: key.y, z: key.z), failed)
    }
}

func resolutionJSON(_ r: Resolution) -> JSONValue {
    .object(JSONObject([
        ("lat", .double(r.lat)), ("lon", .double(r.lon)),
        ("region", r.region.map(JSONValue.int) ?? .null), ("method", str(r.method.rawValue)),
        ("distance_deg", .double(r.distanceDeg)), ("stale", .bool(r.stale)),
    ]))
}

func resolution(_ v: JSONValue) -> Resolution? {
    let r = obj(v)
    guard let lat = number(r["lat"]), let lon = number(r["lon"]), let method = text(r["method"]),
          let distance = number(r["distance_deg"]) else { return nil }
    return Resolution(lat: lat, lon: lon, region: int(r["region"]),
                      method: ResolutionMethod(rawValue: method), distanceDeg: distance,
                      stale: r["stale"] == .bool(true))
}

@Test func resolverAgainstTheTilesPythonWasShown() async throws {
    var m = Mismatches("resolver")
    var fns = Set<String>()
    for row in try rows("resolver") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? "", a = obj(input["args"])
        fns.insert(fn)
        let shown = ShownTiles(tiles: obj(input["tiles"]), events: array(input["events"]))
        let label = "\(fn) \(Py.r(.object(a)))"
        func d(_ key: String) -> Double { number(a[key]) ?? .nan }
        var got: JSONValue
        var unknown: [Int]?
        do {
            switch fn {
            case "region_extent_km":
                got = .double(try await RegionExtent.km(
                    shown, lat: d("lat"), lon: d("lon"), region: int(a["region"]) ?? 0,
                    zoom: int(a["zoom"]) ?? 8, layer: text(a["layer"]) ?? "regions"))
            case "small_regions":
                var candidates: [Int: (lat: Double, lon: Double)] = [:]
                for e in obj(a["candidates"]).entries {
                    let at = array(e.value)
                    candidates[Int(Py.text(e.key)) ?? 0] = (number(at[0]) ?? .nan, number(at[1]) ?? .nan)
                }
                got = .array(try await RegionExtent.small(
                    shown, candidates: candidates, thresholdKm: d("threshold_km"),
                    zoom: int(a["zoom"]) ?? 8).sorted().map(JSONValue.int))
            default:
                let resolver = RegionResolver(
                    catalogue: Set(array(input["catalogue"]).compactMap(int)), tiles: shown,
                    zoom: int(input["zoom"]) ?? 10, tolerance: number(input["tolerance"]) ?? 0.3,
                    layer: text(input["layer"]) ?? "regions")
                switch fn {
                case "from_tiles":
                    got = resolutionJSON(try await resolver.fromTiles(
                        lat: d("lat"), lon: d("lon"), ring: int(a["ring"]) ?? 1))
                case "resolve":
                    got = resolutionJSON(try await resolver.resolve(
                        lat: d("lat"), lon: d("lon"),
                        geocoded: a["geocoded"] == .null ? nil : a["geocoded"]))
                default:
                    let coords = array(a["coords"]).map { c in
                        (lat: number(array(c)[0]) ?? .nan, lon: number(array(c)[1]) ?? .nan)
                    }
                    let all = try await resolver.resolveMany(coords)
                    got = .array(all.sorted { ($0.lat, $0.lon) < ($1.lat, $1.lon) }.map(resolutionJSON))
                }
                unknown = await resolver.unknownIDs.sorted()
            }
        } catch {
            m.check(out["accidental"] == .bool(true), "\(label): \(error), python \(Py.r(.object(out)))")
            continue
        }
        guard let want = out["value"] else {
            m.check(false, "\(label): returned, where Python raised \(text(out["error"]) ?? "?")")
            continue
        }
        // A distance to a polygon is GEOS's arithmetic against ours: within a tolerance.
        m.check(sameJSON(got, want, exact: false),
                "\(label)\n swift  \(Py.repr(got))\n python \(Py.repr(want))")
        if let unknown {
            m.check(Py.eq(.array(unknown.map(JSONValue.int)), out["unknown_ids"] ?? .null),
                    "\(label): unknown ids \(unknown), python \(Py.r(out["unknown_ids"] ?? .null))")
        }
        let problems = await shown.problems
        m.check(problems.isEmpty, "\(label): \(problems.joined(separator: "; "))")
    }
    m.report()
    #expect(fns == ["from_tiles", "resolve_many", "region_extent_km", "small_regions"]
            || fns.count >= 4, "\(fns.sorted())")
}

@Test func geocoderReplies() throws {
    var m = Mismatches("geocoder_reply")
    for row in try rows("geocoder_reply") {
        let input = obj(row["in"]), out = obj(row["out"])
        let resolver = RegionResolver(catalogue: Set(array(input["catalogue"]).compactMap(int)),
                                      tiles: ShownTiles(tiles: JSONObject(), events: []))
        do {
            let got = try resolver.fromGeocoder(input["raw"] ?? .null).map(JSONValue.int) ?? .null
            m.check(out["value"].map { Py.eq(got, $0) } ?? false,
                    "\(Py.r(input["raw"] ?? .null)): \(Py.r(got)), python \(Py.r(.object(out)))")
        } catch {
            m.check(out["accidental"] == .bool(true), "\(error), python \(Py.r(.object(out)))")
        }
    }
    m.report()
}

@Test func coordinateCaches() throws {
    var m = Mismatches("coord_map")
    var whole = 0
    for row in try rows("coord_map") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        func listed(_ rs: [Resolution]) -> JSONValue {
            .array(rs.sorted { ($0.lat, $0.lon) < ($1.lat, $1.lon) }.map(resolutionJSON))
        }
        // A coordinate Python held as an int is written "1,2" there. Swift's are floats.
        let coords = array(input["resolutions"]).flatMap { [obj($0)["lat"], obj($0)["lon"]] }
        let ints = coords.contains { if case .int = $0 { return true } else { return false } }
        do {
            switch fn {
            case "load":
                let got = listed(try CoordMap.load(b64(input["bytes"])))
                m.check(out["value"].map { sameJSON(got, $0, exact: true) } ?? false,
                        "load\n swift  \(Py.repr(got))\n python \(Py.repr(.object(out)))")
            case "params":
                let got = CoordMap.params(b64(input["bytes"]))
                m.check(out["value"].map { Py.eq(got, $0) } ?? false, "params \(Py.r(got))")
            case "save":
                let bytes = try CoordMap.encode(array(input["resolutions"]).compactMap(resolution),
                                                params: input["params"] == .null ? nil : input["params"])
                if ints {
                    whole += 1
                    let mine = listed(try CoordMap.load(bytes)), theirs = listed(try CoordMap.load(b64(out["bytes"])))
                    m.check(sameJSON(mine, theirs, exact: true), "save, read back: \(Py.repr(mine))")
                } else {
                    m.check(bytes == b64(out["bytes"]), "save:\n" + String(decoding: bytes, as: UTF8.self)
                            + "\npython:\n" + String(decoding: b64(out["bytes"]), as: UTF8.self))
                }
            default:
                let got = listed(CoordMap.validOnly(
                    array(input["resolutions"]).compactMap(resolution),
                    catalogue: Set(array(input["catalogue"]).compactMap(int))))
                m.check(out["value"].map { sameJSON(got, $0, exact: true) } ?? false,
                        "valid\n swift  \(Py.repr(got))\n python \(Py.repr(.object(out)))")
            }
        } catch {
            m.check(out["accidental"] == .bool(true), "\(fn): \(error), python \(Py.r(.object(out)))")
        }
    }
    m.report()
    #expect(whole <= 4, "\(whole) caches with whole-number coordinates compared by meaning only")
}
