import Foundation
import Testing
@testable import WanderCLI
@testable import WanderGeo
@testable import WanderModel
@testable import WanderRead
@testable import WanderReview
#if canImport(SQLite3)
import SQLite3
#endif

/// The server of a test: each action answered by what it holds, the rest refused.
private final class Server: Wire, @unchecked Sendable {
    let answers: [String: String]
    init(_ answers: [String: String]) { self.answers = answers }

    func post(_ request: WireRequest) async -> WireAnswer {
        for (action, body) in answers where request.url.hasSuffix(action) {
            return .response(status: 200, reason: "OK", location: nil, body: Array(body.utf8), received: body.utf8.count)
        }
        return .response(status: 404, reason: "Not Found", location: nil, body: [], received: 0)
    }
}

/// A library of the photos given.
private struct Library: PhotoSource {
    let photos: [PhotoAsset]
    func describe() async throws(PhotoSourceError) -> SourceDescription {
        SourceDescription(name: "test", coverage: Coverage(spans: []), tellsOrigin: .full, localClock: .recorded,
                          excludesReceived: true, excludesScreenshots: true, writeEligible: false)
    }
    func points(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoPoint] { [] }
    func assets(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoAsset] { photos }
    func withoutLocation(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [DatedPhoto] { [] }
}

/// Region 7 is a box of a degree; nothing else is anywhere.
private struct OneBox: TileSource {
    func shapes(_ key: TileKey) async -> (shapes: [TileShape], failed: Bool) {
        let b = TileMath.bounds(x: key.x, y: key.y, z: key.z)
        let (w, e, s, n) = (max(10.0, b.west), min(11.0, b.east), max(50.0, b.south), min(51.0, b.north))
        guard w < e, s < n else { return ([], false) }
        return ([TileShape(properties: JSONObject([("id", .int(7))]), shape: .polygons([GeoPolygon(shell: [
            GeoPoint(x: w, y: s), GeoPoint(x: e, y: s), GeoPoint(x: e, y: n), GeoPoint(x: w, y: n), GeoPoint(x: w, y: s),
        ])]))], false)
    }
}

private func photo(_ id: String, _ day: Int, _ lat: Double, _ lon: Double) -> PhotoAsset {
    PhotoAsset(id: id, taken: Moment(Day(2026, 5, day), hour: 12), takenUTC: Moment(Day(2026, 5, day), hour: 10),
               zone: 7200, lat: lat, lon: lon, origin: .ownCamera, originalName: "IMG_\(id).HEIC",
               directory: "0", filename: "\(id).heic")
}

/// `evidence` grades the photos of a claimed region, names the claimed region with none, and
/// writes the three files, sending nothing but reads.
@Test func evidenceWritesTheDossierOfWhatTheLibraryHolds() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("evidence-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: root) }
    let server = Server([
        "user/status-quick": #"{"uid": 42}"#,
        "regions/get-regions-list-2": #"{"result": "OK", "data": {"7": {"id": 7, "name": "Boxland"}, "8": {"id": 8, "name": "Elsewhere"}}}"#,
        "maps/get-visited-regions-ids-simple": #"{"ids": [7, 8]}"#,
    ])
    let client = try LiveReadClient(token: "00000000-0000-0000-0000-000000000000", wire: server)
    let console = CapturedConsole()
    var o = EvidenceOptions(library: root + "/lib.photoslibrary", cache: root + "/coords.json")
    o.out = root + "/out"
    o.sinceText = "2026-05-01"
    let photos = [photo("a", 1, 50.2, 10.2), photo("b", 2, 50.5, 10.5), photo("c", 3, 50.8, 10.8),
                  photo("sea", 3, 0.5, 0.5)]
    let status = try await EvidenceRun.run(
        o, reads: CachedReads(live: client.reads, cache: ReadCache(root: root + "/cache")),
        source: Library(photos: photos), tiles: OneBox(), console: console)
    #expect(status == 0, "\(console.stderr)")
    let md = try String(contentsOfFile: root + "/out/index.md", encoding: .utf8)
    #expect(md.contains("NomadMania account **42**"))
    #expect(md.contains("4 photos read, 1 in no region"))
    #expect(md.contains("| serial | 1 |") && md.contains("| none | 1 |"))
    #expect(md.contains("- Elsewhere (8)"))
    #expect(FileManager.default.fileExists(atPath: root + "/out/evidence.json"))
    #expect(FileManager.default.fileExists(atPath: root + "/out/export-from-photos.applescript"))
    #expect(console.stdout.contains("claimed regions 2: 0 strong, 1 serial, 0 thin, 1 with nothing"))
    #expect(console.stdout.contains("This wrote nothing to NomadMania."))
    #expect(FileManager.default.fileExists(atPath: root + "/coords.json"), "the coordinates are kept for next time")

    // A second run asks no tile: every coordinate is in the cache now.
    o.noResolve = true
    let again = CapturedConsole()
    let status2 = try await EvidenceRun.run(
        o, reads: CachedReads(live: client.reads, cache: ReadCache(root: root + "/cache")),
        source: Library(photos: photos), tiles: OneBox(), console: again)
    #expect(status2 == 0 && !again.stderr.contains("are unresolved"), "\(again.stderr)")
}

#if canImport(SQLite3)

private struct DatabaseError: Error { let message: String }

/// The photos given in a Photos database at `library`, one more in the bin, as Photos keeps
/// them: seconds since 2001, the zone beside them.
private func photosDatabase(_ photos: [PhotoAsset], at library: String) throws {
    try FileManager.default.createDirectory(atPath: library + "/database", withIntermediateDirectories: true)
    var db: OpaquePointer?
    guard sqlite3_open_v2(library + "/database/Photos.sqlite", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,
                          nil) == SQLITE_OK else { throw DatabaseError(message: "cannot make the database") }
    defer { sqlite3_close_v2(db) }
    var sql = """
        CREATE TABLE ZASSET (Z_PK INTEGER PRIMARY KEY, ZUUID VARCHAR, ZDATECREATED TIMESTAMP, ZLATITUDE FLOAT,
            ZLONGITUDE FLOAT, ZDIRECTORY VARCHAR, ZFILENAME VARCHAR, ZFAVORITE INTEGER, ZKIND INTEGER,
            ZKINDSUBTYPE INTEGER, ZTRASHEDSTATE INTEGER, ZSAVEDASSETTYPE INTEGER, ZMOMENT INTEGER);
        CREATE TABLE ZADDITIONALASSETATTRIBUTES (Z_PK INTEGER PRIMARY KEY, ZASSET INTEGER,
            ZTIMEZONEOFFSET INTEGER, ZORIGINALFILENAME VARCHAR, ZCAMERACAPTUREDEVICE INTEGER,
            ZIMPORTEDBYBUNDLEIDENTIFIER VARCHAR);
        CREATE TABLE ZMOMENT (Z_PK INTEGER PRIMARY KEY, ZTITLE VARCHAR);

        """
    for (i, p) in (photos + [photo("binned", 2, 50.3, 10.3)]).enumerated() {
        let utc = Double(p.takenUTC!.micros) / 1e6 - 978_307_200
        sql += "INSERT INTO ZASSET VALUES (\(i + 1), '\(p.id)', \(utc), \(p.lat), \(p.lon), '\(p.directory)', "
            + "'\(p.filename)', 0, 0, 0, \(p.id == "binned" ? 1 : 0), 3, NULL);\n"
            + "INSERT INTO ZADDITIONALASSETATTRIBUTES VALUES (\(i + 1), \(i + 1), \(p.zone!), "
            + "'\(p.originalName)', 0, 'com.apple.camera');\n"
    }
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
        throw DatabaseError(message: String(cString: sqlite3_errmsg(db)))
    }
}

/// The same run through the Mac's reader: the four photos written to a Photos database the
/// test makes, read by `PhotosLibrarySource` as `evidence` opens it, and the dossier the same.
@Test func evidenceReadsAPhotosDatabaseThroughTheMacsReader() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("evidence-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: root) }
    let server = Server([
        "user/status-quick": #"{"uid": 42}"#,
        "regions/get-regions-list-2": #"{"result": "OK", "data": {"7": {"id": 7, "name": "Boxland"}, "8": {"id": 8, "name": "Elsewhere"}}}"#,
        "maps/get-visited-regions-ids-simple": #"{"ids": [7, 8]}"#,
    ])
    let client = try LiveReadClient(token: "00000000-0000-0000-0000-000000000000", wire: server)
    let photos = [photo("a", 1, 50.2, 10.2), photo("b", 2, 50.5, 10.5), photo("c", 3, 50.8, 10.8),
                  photo("sea", 3, 0.5, 0.5)]
    let library = root + "/lib.photoslibrary"
    try photosDatabase(photos, at: library)
    let source = try #require(PhotoLibraries.open(library))
    func seen(_ a: PhotoAsset) -> String {
        "\(a.id) \(a.taken) \(a.takenUTC.map(String.init(describing:)) ?? "-") \(a.zone ?? 0) \(a.lat) \(a.lon) "
            + "\(a.origin) \(a.originalName) \(a.directory)/\(a.filename)"
    }
    #expect(try await source.assets(in: .everything, origins: nil).map(seen) == photos.map(seen))

    let console = CapturedConsole()
    var o = EvidenceOptions(library: library, cache: root + "/coords.json")
    o.out = root + "/out"
    o.since = Day(2026, 5, 2)
    o.sinceText = "2026-05-02"
    let status = try await EvidenceRun.run(
        o, reads: CachedReads(live: client.reads, cache: ReadCache(root: root + "/cache")),
        source: source, tiles: OneBox(), console: console)
    #expect(status == 0, "\(console.stderr)")
    let md = try String(contentsOfFile: root + "/out/index.md", encoding: .utf8)
    #expect(md.contains("3 photos read, 1 in no region"), "the window starts on the 2nd: \(md.prefix(800))")
    #expect(md.contains("- Elsewhere (8)"))
    #expect(console.stderr.contains("reading \(library)..."))
    #expect(console.stdout.contains("claimed regions 2: 0 strong, 0 serial, 1 thin, 1 with nothing"), "\(console.stdout)")

    // A library that is not there stops the command in the reader's words, after the reads.
    let missing = CapturedConsole()
    var gone = o
    gone.library = root + "/gone.photoslibrary"
    let status2 = try await EvidenceRun.run(
        gone, reads: CachedReads(live: client.reads, cache: ReadCache(root: root + "/cache")),
        source: try #require(PhotoLibraries.open(gone.library)), tiles: OneBox(), console: missing)
    #expect(status2 == 2)
    #expect(missing.stderr.contains("error: no Photos database at \(root)/gone.photoslibrary/database/Photos.sqlite"))
}

#else

/// No library reader on this build: refused, and nothing read.
@Test func evidenceWithoutALibraryReaderSaysSo() async {
    let console = CapturedConsole()
    let status = await CLI.run(["evidence"], console: console, environment: ["NM_TOKEN": "00000000-0000-0000-0000-000000000000"],
                               cwd: "/")
    #expect(status == 2)
    #expect(console.stderr.contains("needs the Mac's reader"))
}

#endif
