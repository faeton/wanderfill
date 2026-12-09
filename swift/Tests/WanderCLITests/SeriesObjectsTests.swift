import Foundation
import Testing
@testable import WanderCLI
@testable import WanderGeo
@testable import WanderModel
@testable import WanderRead

/// A `series2` tile of one object, written out byte by byte: one layer `series` of extent
/// 4096 with one point, tagged with `id` and `series_id`. `y` counts down from the north
/// edge, as a tile's own numbers do.
func seriesTile(id: Int, series: Int, x: Int, y: Int) -> [UInt8] {
    func varint(_ n: Int) -> [UInt8] {
        var v = UInt64(n), out: [UInt8] = []
        while v >= 0x80 {
            out.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        return out + [UInt8(v)]
    }
    func field(_ number: Int, _ body: [UInt8]) -> [UInt8] { [UInt8(number << 3 | 2)] + varint(body.count) + body }
    let geometry = [9] + varint(x << 1) + varint(y << 1)  // MoveTo, one point; both zigzag
    let feature = field(2, [0, 0, 1, 1]) + [0x18, 1] + field(4, geometry)
    let layer = field(1, Array("series".utf8)) + field(2, feature)
        + field(3, Array("id".utf8)) + field(3, Array("series_id".utf8))
        + field(4, [0x20] + varint(id)) + field(4, [0x20] + varint(series))
        + [0x28] + varint(4096) + [0x78, 2]
    return field(3, layer)
}

/// The tile server of a test: these tiles, a 204 everywhere else, and no answer at all
/// for the ones in `dead`.
struct FewTiles: TileWire {
    var tiles: [TileKey: [UInt8]]
    var dead: Set<TileKey> = []

    func get(_ key: TileKey) async -> TileAnswer {
        if dead.contains(key) { return .failed }
        guard let body = tiles[key] else { return .response(status: 204, body: []) }
        return .response(status: 200, body: body)
    }
}

/// One object in the middle of guide tile (2, 1) at z2, which is the north-west corner of
/// z9 tile (320, 192).
private let guideTile = TileKey("series2", 2, 2, 1)
private let fineTile = TileKey("series2", 9, 320, 192)
private let oneObject = FewTiles(tiles: [
    guideTile: seriesTile(id: 7, series: 22, x: 2048, y: 2048),
    fineTile: seriesTile(id: 7, series: 22, x: 0, y: 0),
])

/// `series-objects harvest` says what it read at each zoom, writes the file with its date,
/// and needs no token.
@Test func aHarvestWritesTheFileAndSaysWhatItRead() async throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let console = CapturedConsole()
    let out = root + "/made/series-objects.bin"
    let status = await SeriesObjectsRun.harvest(console, out: out, guideZoom: 2, jobs: 3,
                                                cache: root + "/tiles", wire: oneObject,
                                                made: "2026-12-09")
    #expect(status == 0)
    #expect(console.stdout == """
        series2 z2: 16 tiles read, 1 with objects, 0 failed
        series2 z9: 4 tiles read, 1 with objects, 0 failed
        1 objects of 1 series
        every object z9 shows is shown at z2, and every one z2 shows was found at z9
        wrote \(out) (29 bytes), made 2026-12-09

        """)
    #expect(console.stderr.hasPrefix("reading series2 z2 whole (16 tiles), then z9 where it shows "
                                     + "objects, 3 at a time; tiles are kept in \(root)/tiles\n"))
    #expect(console.stderr.contains("  series2 z2 16/16\n") && console.stderr.contains("  series2 z9 4/4\n"))

    let file = try SeriesObjects(decoding: [UInt8](try Data(contentsOf: URL(fileURLWithPath: out))))
    #expect(file.made == "2026-12-09" && file.zoom == 9 && file.tilesRead == 20)
    #expect(file.objects.map(\.id) == [7] && file.counts == [22: 1])
    // The corner of z9 tile (320, 192): 45 degrees east, and the latitude of that row.
    #expect(file.objects[0].lon == 45 && abs(file.objects[0].lat - TileMath.rowLat(192, z: 9)) < 1e-6)
}

/// R8: with a tile that did not arrive there is no file, the tile is named, and the status
/// is 3. A file with a hole in it would be bundled as if it were the whole map.
@Test func aHarvestWithATileNotReadWritesNothing() async throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    var wire = oneObject
    wire.dead = [fineTile]
    let console = CapturedConsole()
    let out = root + "/series-objects.bin"
    let status = await SeriesObjectsRun.harvest(console, out: out, guideZoom: 2, jobs: 4,
                                                cache: root + "/tiles", wire: wire, made: "2026-12-09")
    #expect(status == 3)
    #expect(!FileManager.default.fileExists(atPath: out))
    #expect(console.stdout.contains("series2 z9: 4 tiles read, 0 with objects, 1 failed\n"))
    #expect(console.stdout.contains("not the same as empty:\n  series2/9/320/192\n"))
    #expect(console.stdout.contains("1 objects were shown and are in no z9 tile where they belong (7)."))
    #expect(console.stdout.hasSuffix("incomplete: nothing written. Run it again: tiles already "
                                     + "read are not asked for twice.\n"))

    // The second run, with the tile answering, reads from the first one's cache.
    let again = CapturedConsole()
    #expect(await SeriesObjectsRun.harvest(again, out: out, guideZoom: 2, jobs: 4, cache: root + "/tiles",
                                           wire: FewTiles(tiles: [fineTile: oneObject.tiles[fineTile]!]),
                                           made: "2026-12-09") == 0)
    #expect(FileManager.default.fileExists(atPath: out))
}

private func answer(_ text: String) throws -> JSONValue { try JSONParser.parse(Array(text.utf8)) }

private func objects(_ counts: [Int: Int]) throws -> SeriesObjects {
    var all: [SeriesObjects.Object] = []
    for (series, n) in counts {
        for i in 0..<n { all.append(.init(id: series * 1000 + i, seriesID: series, latE7: 0, lonE7: 0)) }
    }
    return try SeriesObjects(made: "2026-12-09", zoom: 9, tilesRead: 12345, objects: all)
}

/// `series-objects check`: every series of `series/get-list` beside the file's count, and
/// status 1 when one differs.
@Test func theCheckPrintsEachSeriesDifference() throws {
    let list = try answer("""
        {"result": "OK", "data": [
          {"id": 22, "name": "World Heritage Sites", "count": 5, "icon": "", "new_icon": "", "label": true, "new": 0},
          {"id": 1, "name": "World Capitals", "count": 3, "icon": "", "new_icon": "", "label": true, "new": 0},
          {"id": 5, "name": "Air\\u001bports", "count": 2, "icon": "", "new_icon": "", "label": false, "new": 1}]}
        """)
    let equal = CapturedConsole()
    #expect(try SeriesObjectsRun.compare(try objects([1: 3, 22: 5, 5: 2]), path: "o.bin", with: list, equal) == 0)
    #expect(equal.stdout == """
        o.bin: made 2026-12-09 from z9, 12,345 tiles read
        series   file  get-list  difference  name
             1      3         3           0  World Capitals
             5      2         2           0  Airports
            22      5         5           0  World Heritage Sites

        3 series in get-list, 3 in the file: every count is equal. 10 objects in the file, 10 in get-list.

        """)

    // One short, one over, one the file has none of, and one get-list does not know.
    let differ = CapturedConsole()
    #expect(try SeriesObjectsRun.compare(try objects([1: 4, 22: 3, 73: 2]), path: "o.bin", with: list, differ) == 1)
    #expect(differ.stdout == """
        o.bin: made 2026-12-09 from z9, 12,345 tiles read
        series   file  get-list  difference  name
             1      4         3          +1  World Capitals
             5      0         2          -2  Airports
            22      3         5          -2  World Heritage Sites
            73      2         -          +2  (not in get-list)

        3 series in get-list, 3 in the file: 4 differ. 9 objects in the file, 10 in get-list.

        """)
}

/// An answer without its list is an error, and not a list of no series against which
/// every count in the file would be "over".
@Test func anAnswerWithoutItsListIsNotAnEmptyOne() throws {
    let file = try objects([1: 1])
    for text in [#"{"result": "OK"}"#, #"{"result": "OK", "data": []}"#, #"[1, 2]"#,
                 #"{"data": [{"id": "1", "count": 3}]}"#, #"{"data": [{"id": 1, "name": "x"}]}"#] {
        let console = CapturedConsole()
        #expect(throws: ReadError.self, "\(text)") {
            try SeriesObjectsRun.compare(file, path: "o.bin", with: try answer(text), console)
        }
        #expect(console.stdout == "", "nothing printed before the answer is known to be whole")
    }
}

/// `--ids`: which objects, by id, are in the file and not in a series' list, and the
/// other way. A list that could not be read is said so, and is not a list of nothing.
@Test func theCheckNamesTheIdsThatDiffer() throws {
    let file = try SeriesObjects(made: "2026-12-09", zoom: 9, tilesRead: 1, objects: [
        .init(id: 10, seriesID: 1, latE7: 0, lonE7: 0), .init(id: 11, seriesID: 1, latE7: 0, lonE7: 0),
        .init(id: 20, seriesID: 22, latE7: 0, lonE7: 0), .init(id: 21, seriesID: 22, latE7: 0, lonE7: 0),
        .init(id: 1234, seriesID: 22, latE7: 0, lonE7: 0), .init(id: 30, seriesID: 5, latE7: 0, lonE7: 0),
    ])
    let console = CapturedConsole()
    let status = SeriesObjectsRun.compareIDs(file, lists: [
        (1, [10, 11], ""), (5, nil, "V2/: HTTP 500"), (22, [20, 7, 9], ""), (60, [], ""),
    ], console)
    #expect(status == 1)
    #expect(console.stdout == """

        ids, the file beside each series' own list:
        series 5: its list could not be read: V2/: HTTP 500
        series 22: 2 in the file only: 21, 1234
        series 22: 2 in the list only: 7, 9
        2 of 4 series have the same ids in the file and in their list.

        """)
    let equal = CapturedConsole()
    #expect(SeriesObjectsRun.compareIDs(file, lists: [(1, [10, 11], "")], equal) == 0)

    // `items2`: ids as numbers or as their text, and nothing else.
    #expect(try SeriesObjectsRun.items(try answer(#"{"items2": [{"id": 7, "name": "a"}, {"id": "9"}]}"#)) == [7, 9])
    for text in [#"{"visited": []}"#, #"{"items2": [{"name": "a"}]}"#, #"{"items2": [{"id": "x"}]}"#, #"{"items2": [3]}"#] {
        #expect(throws: ReadError.self, "\(text)") { try SeriesObjectsRun.items(try answer(text)) }
    }
}

/// A file that is not one ends the check before any request, with status 2.
@Test func aFileThatIsNotOneIsAnErrorBeforeAnyRequest() async throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    try write("not the file", root + "/o.bin")
    #expect(throws: ReadError.self) { try SeriesObjectsRun.load(root + "/o.bin") }
    #expect(throws: ReadError.self) { try SeriesObjectsRun.load(root + "/absent.bin") }

    // Through the command line: a token is asked for by `check`, and not by `harvest`.
    let none = CapturedConsole()
    #expect(await CLI.run(["series-objects", "check", root + "/o.bin"], console: none,
                          environment: [:], cwd: root + "/repo") == 1)
    #expect(none.stderr.hasPrefix("No token."))
    for argv in [["series-objects"], ["series-objects", "harvest"], ["series-objects", "check"],
                 ["series-objects", "harvest", "--out", "x", "--jobs", "0"]] {
        let console = CapturedConsole()
        #expect(await CLI.run(argv, console: console, environment: [:], cwd: root) == 2, "\(argv)")
        #expect(console.stdout == "" && !console.stderr.isEmpty)
    }
    let help = CapturedConsole()
    #expect(await CLI.run(["series-objects", "harvest", "--help"], console: help, environment: [:],
                          cwd: root) == 0)
    #expect(help.stdout.contains("--guide-zoom") && help.stderr == "")
}

@Test func theDateOfAFileIsTodayInUTC() {
    #expect(SeriesObjectsRun.today(Date(timeIntervalSince1970: 1_796_774_399)) == "2026-12-08")
    #expect(SeriesObjectsRun.today(Date(timeIntervalSince1970: 1_796_774_400)) == "2026-12-09")
    #expect(SeriesObjectsRun.cacheDirectory(made: "2026-12-09").hasSuffix("/.cache/wanderfill/series-harvest/2026-12-09"))
}
