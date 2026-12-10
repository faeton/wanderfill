import Foundation
import Testing
@testable import WanderCLI
@testable import WanderGeo
@testable import WanderModel
@testable import WanderRead
@testable import WanderReview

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

/// No library reader on this build: refused, and nothing read.
@Test func evidenceWithoutALibraryReaderSaysSo() async {
    let console = CapturedConsole()
    let status = await CLI.run(["evidence"], console: console, environment: ["NM_TOKEN": "00000000-0000-0000-0000-000000000000"],
                               cwd: "/")
    #expect(status == 2)
    #expect(console.stderr.contains("needs the Mac's reader"))
}
