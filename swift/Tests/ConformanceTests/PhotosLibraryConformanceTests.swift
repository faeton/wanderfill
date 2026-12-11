#if canImport(SQLite3)
import Foundation
import SQLite3
import Testing
@testable import WanderModel
@testable import WanderPhotosLibrary
@testable import WanderReview

// `photos_library` (tests/conformance_review.py): each reading of `PhotosAppSource` a Python
// test made, with the database it read. The database is made again here with the system's
// SQLite, from its schema and its rows, and read by `PhotosLibrarySource` as Python read it
// (the `read...` methods: Python's readings, without the protocol's refusal of an origin the
// library cannot tell).
//
// Only where there is a `SQLite3` module, which is a Mac: on Linux the reader is not built.
// Floats are compared exactly, the sign of a zero included: nothing here goes through libm,
// and `ROUND` is SQLite's on both sides.

/// The database a fixture describes, at `path`: the schema in the order it was made, and the
/// rows with their rowids and storage classes. Or the raw bytes of a file that is not one.
private func makeDatabase(_ spec: JSONObject, at path: String) throws {
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                            withIntermediateDirectories: true)
    if spec["raw"] != nil {
        try Data(try payload(spec["raw"])).write(to: URL(fileURLWithPath: path))
        return
    }
    var db: OpaquePointer?
    guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let db else {
        throw FixtureError.shape("open \(path)")
    }
    defer { sqlite3_close_v2(db) }
    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw FixtureError.shape(String(cString: sqlite3_errmsg(db)))
        }
    }
    try exec("BEGIN")
    for sql in array(spec["schema"]) { try exec(text(sql)!) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for e in obj(spec["tables"]).entries {
        let table = obj(e.value)
        let columns = array(table["columns"]).map { "\"\(text($0)!)\"" }
        let sql = "INSERT INTO \"\(Py.text(e.key))\" (rowid, \(columns.joined(separator: ", "))) VALUES ("
            + Array(repeating: "?", count: columns.count + 1).joined(separator: ", ") + ")"
        for row in array(table["rows"]) {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw FixtureError.shape(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            for (i, v) in array(row).enumerated() {
                let at = Int32(i + 1)
                switch v {
                case .null: sqlite3_bind_null(stmt, at)
                case .int(let n): sqlite3_bind_int64(stmt, at, Int64(n))
                case .double(let x): sqlite3_bind_double(stmt, at, x)
                case .string(let s): sqlite3_bind_text(stmt, at, Py.text(s), -1, transient)
                case .object(let o):
                    let bytes = [UInt8](Data(base64Encoded: text(o["blob"])!)!)
                    _ = bytes.withUnsafeBytes { sqlite3_bind_blob(stmt, at, $0.baseAddress, Int32(bytes.count), transient) }
                default: throw FixtureError.shape("a value of the database: \(Py.r(v))")
                }
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw FixtureError.shape(String(cString: sqlite3_errmsg(db)))
            }
        }
    }
    try exec("COMMIT")
}

/// Equal JSON, floats exactly and with the sign of a zero.
private func same(_ a: JSONValue, _ b: JSONValue) -> Bool {
    switch (a, b) {
    case let (.array(x), .array(y)):
        return x.count == y.count && zip(x, y).allSatisfy { same($0, $1) }
    case let (.object(x), .object(y)):
        return x.count == y.count && x.entries.allSatisfy { e in y[e.key].map { same(e.value, $0) } ?? false }
    case let (.double(x), .double(y)):
        return (x == y && x.sign == y.sign) || (x.isNaN && y.isNaN)
    case (.double, _), (_, .double):
        return false
    default:
        return Py.eq(a, b) && a.isBool == b.isBool
    }
}

private extension JSONValue {
    var isBool: Bool { if case .bool = self { return true } else { return false } }
}

private func optional(_ s: String?) -> JSONValue { s.map(str) ?? .null }

private func assetJSON(_ a: PhotoAsset) -> JSONValue {
    .object(JSONObject([
        ("uuid", str(a.id)), ("taken", str(a.taken.description)),
        ("taken_utc", optional(a.takenUTC?.description)), ("zone", a.zone.map(JSONValue.int) ?? .null),
        ("lat", .double(a.lat)), ("lon", .double(a.lon)), ("directory", str(a.directory)),
        ("filename", str(a.filename)), ("original_name", str(a.originalName)), ("place", str(a.place)),
        ("selfie", .bool(a.selfie)), ("favorite", .bool(a.favorite)), ("video", .bool(a.video)),
        ("importer", optional(a.importer)), ("camera", optional(a.camera)), ("origin", str(a.origin.rawValue)),
    ]))
}

/// Python's photo as Swift keeps one: `captured` is kept only where it decides the origin,
/// with no bundle id (`byCaptureSource`).
private func pythonAsset(_ v: JSONValue) -> (JSONValue, byCapture: Bool) {
    var o = JSONObject()
    var captured = false, importer = false
    for e in obj(v).entries {
        let key = Py.text(e.key)
        if key == "captured" { captured = e.value == .bool(true); continue }
        if key == "importer" { importer = e.value != .null }
        o[e.key] = e.value
    }
    return (.object(o), captured && !importer)
}

private func errorKind(_ python: String) -> PhotoSourceError.Kind {
    switch python {
    case "FileNotFoundError": return .notFound
    case "ValueError": return .refused
    default: return .unreadable
    }
}

@Test func photosLibraryReadsAsPythonDoes() throws {
    var m = Mismatches("photos_library")
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("wf-photos-conformance-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: root) }
    var seen: [String: Int] = [:]
    for (n, row) in try rows("photos_library").enumerated() {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        let base = root + "/\(n)"
        let library = PhotosLibrarySource(library: base + "/library", precision: int(input["precision"]) ?? 3)
        if case .object(let spec) = input["database"] {
            try makeDatabase(spec, at: library.databasePath)
        }
        func day(_ v: JSONValue?) -> Day? { text(v).map { try! Day.fromisoformat(JSONString($0)) } }
        let window = PhotoWindow(since: day(input["since"]), until: day(input["until"]))
        let origins: Set<Origin>? = input["origins"] == .null ? nil
            : Set(array(input["origins"]).map { Origin(rawValue: text($0)!)! })

        let got: Result<(JSONValue, PhotosLibrarySource.Columns, [Bool]), PhotoSourceError>
        do throws(PhotoSourceError) {
            switch fn {
            case "assets":
                let r = try library.readAssets(in: window, origins: origins)
                got = .success((.array(r.value.map(assetJSON)), r.columns, r.value.map(\.byCaptureSource)))
            case "points":
                let r = try library.readPoints(in: window, origins: origins)
                got = .success((.array(r.value.map {
                    .array([str($0.day.description), .double($0.lat), .double($0.lon), .int($0.count)])
                }), r.columns, []))
            case "without_location":
                let r = try library.readWithoutLocation(in: window, origins: origins)
                got = .success((.array(r.value.map {
                    .array([str($0.id), str($0.date.description), str($0.origin.rawValue), .bool($0.byCaptureSource)])
                }), r.columns, []))
            default:
                m.check(false, "no such reading: \(fn)")
                continue
            }
        } catch {
            got = .failure(error)
        }
        try? FileManager.default.removeItem(atPath: base)

        let shown = { (s: String) in s.replacingOccurrences(of: base, with: "/conformance-root") }
        let what = "\(fn) of \(Py.r(row["in"]!).prefix(300))"
        if let error = text(out["error"]) {
            switch got {
            case .success:
                m.check(false, "\(what): Python raised \(error), Swift read it")
            case .failure(let e):
                if out["accidental"] == .bool(true) {
                    m.check(true, "")
                } else {
                    m.check(e.kind == errorKind(error) && shown(e.message) == text(out["message"]),
                            "\(what): Swift \(e.kind) \(shown(e.message)), Python \(error) \(text(out["message"]) ?? "")")
                }
            }
            continue
        }
        switch got {
        case .failure(let e):
            m.check(false, "\(what): Swift refused \(e.message)")
        case .success(let (value, columns, byCapture)):
            var want = out["value"]!
            var wantByCapture: [Bool] = []
            if fn == "assets" {
                let pairs = array(want).map(pythonAsset)
                want = .array(pairs.map(\.0))
                wantByCapture = pairs.map(\.byCapture)
            }
            let columnsAgree = out["importer_column"] == .bool(columns.importer)
                && out["capture_column"] == .bool(columns.capture)
                && out["records_origin"] == .bool(columns.recordsOrigin)
            m.check(same(value, want) && byCapture == wantByCapture && columnsAgree,
                    "\(what):\nswift \(Py.r(value).prefix(1500)) \(columns)\npython \(Py.r(want).prefix(1500))")
        }
    }
    m.report()
    #expect(seen.keys.sorted() == ["assets", "points", "without_location"], "\(seen)")
}
#endif
