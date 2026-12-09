import Foundation
import Testing
import WanderModel
@testable import WanderRead

// `profileMarks` and its snapshot, against the public API (a client that answers from
// memory) and against the live client over a transport that records what it was sent.

private func threeSeries() -> MemoryClient {
    var client = MemoryClient()
    client.index = [
        .init(id: SeriesID(raw: 22), name: "World Heritage Sites", count: 1273),
        .init(id: SeriesID(raw: 1), name: "World Capitals", count: 211),
        .init(id: SeriesID(raw: 5), name: "Airports", count: 900),
    ]
    return client
}

@Test func theMarksHoldTheVisitedRegionsTheNamesAndEachSeriesInTheOrderOfTheList() async throws {
    let marks = try await threeSeries().profileMarks()
    #expect(marks.visitedRegions == [RegionID(raw: 181)])
    #expect(marks.regions == [RegionID(raw: 181), RegionID(raw: 570)])
    #expect(marks.regionNames == [RegionID(raw: 181): "Iceland"], "a region with no name gets none")
    #expect(marks.listedSeries.map(\.id.raw) == [22, 1, 5])
    #expect(marks.listedSeries.map(\.name) == ["World Heritage Sites", "World Capitals", "Airports"])
    #expect(marks.listedSeries[0].count == 1273)
    #expect(marks.seriesComplete && marks.seriesNotRead.isEmpty)
    #expect(marks.ticked(in: SeriesID(raw: 1)) == [7])
    #expect(marks.tick(SeriesItem(series: SeriesID(raw: 1), item: 7)) == .ticked)
    #expect(marks.tick(SeriesItem(series: SeriesID(raw: 1), item: 8)) == .notTicked)
    #expect(marks.tickedObjects.count == 3)
}

/// R8: the series that did not arrive is unknown. It is not a series with nothing ticked,
/// and the others and the visited fill are still there.
@Test func aSeriesThatDidNotArriveIsNotReadAndNotEmpty() async throws {
    var client = threeSeries()
    client.unread = [SeriesID(raw: 1): .transport, SeriesID(raw: 5): .unproven]
    let marks = try await client.profileMarks()
    #expect(marks.seriesNotRead == [SeriesID(raw: 1), SeriesID(raw: 5)])
    #expect(!marks.seriesComplete)
    #expect(marks.ticked(in: SeriesID(raw: 1)) == nil, "not an empty set")
    #expect(marks.marks(of: SeriesID(raw: 1))?.state == .notRead(.transport))
    #expect(marks.marks(of: SeriesID(raw: 5))?.state == .notRead(.unproven))
    #expect(marks.tick(SeriesItem(series: SeriesID(raw: 1), item: 7)) == .unknown)
    #expect(marks.tick(SeriesItem(series: SeriesID(raw: 22), item: 7)) == .ticked)
    #expect(marks.tick(SeriesItem(series: SeriesID(raw: 999), item: 7)) == .unknown,
            "a series the list does not have")
    #expect(marks.visitedRegions == [RegionID(raw: 181)])
}

@Test func withoutTheListOfSeriesNoSeriesIsKnownAndTheFillIsStillShown() async throws {
    var client = threeSeries()
    client.index = nil
    let marks = try await client.profileMarks()
    #expect(marks.series == .notRead(.unproven))
    #expect(marks.listedSeries.isEmpty && !marks.seriesComplete)
    #expect(marks.tick(SeriesItem(series: SeriesID(raw: 1), item: 7)) == .unknown)
    #expect(marks.visitedRegions == [RegionID(raw: 181)])
}

/// Without the visited regions there is nothing honest to paint: an empty fill reads as
/// a profile with nothing visited.
@Test func withoutTheVisitedRegionsThereAreNoMarksAtAll() async {
    var client = threeSeries()
    client.visited = nil
    await #expect(throws: ReadError.self) { try await client.profileMarks() }
}

@Test func aRefusedTokenStopsTheReadWhereverItTurnsUp() async {
    var client = threeSeries()
    client.unread = [SeriesID(raw: 22): .auth]
    do {
        _ = try await client.profileMarks(atOnce: 1)
        Issue.record("marks from a refused token")
    } catch {
        #expect(error.kind == .auth)
    }
}

@Test func onlySomeSeriesCanBeAskedFor() async throws {
    let marks = try await threeSeries().profileMarks(only: [SeriesID(raw: 5)])
    #expect(marks.listedSeries.map(\.id.raw) == [5])
}

/// The live client: the three lists first, then every series, never more than four at
/// once, and no request that is not a read.
@Test func theLiveClientReadsEverySeriesFourAtATime() async throws {
    let rows = (1...9).map { #"{"id":\#($0),"name":"S\#($0)","count":3,"icon":"i","new_icon":"n","label":true,"new":0}"# }
    let (c, t) = client([
        "maps/get-visited-regions-ids-simple": #"{"result":"OK","ids":[181]}"#,
        "regions/get-regions-list-2": #"{"result":"OK","data":{"181":{"name":"Iceland"}}}"#,
        "series/get-list": #"{"result":"OK","data":[\#(rows.joined(separator: ","))]}"#,
        "V2/": #"{"title":"T","items2":[{"id":7,"name":"Seven"}],"visited":["7"],"score":1,"max":1}"#,
    ])
    t.delay = .milliseconds(20)
    let marks = try await c.profileMarks()
    #expect(marks.listedSeries.count == 9 && marks.seriesComplete)
    #expect(marks.listedSeries.allSatisfy { $0.ticked == [7] })
    #expect(Array(t.sent.prefix(3)) == [.visitedRegionIDs, .regionsList, .seriesList])
    let asked = t.sent.dropFirst(3)
    #expect(asked.count == 9
        && (1...9).allSatisfy { asked.contains(ReadEndpoint.seriesSingle($0, lang: "en")) })
    #expect(t.mostAtOnce <= 4 && t.mostAtOnce > 1, "\(t.mostAtOnce) at once")
}

@Test func theNamesInTheMarksCanBeSearched() async throws {
    var client = threeSeries()
    client.catalogue = RegionCatalogue([
        .init(id: RegionID(raw: 181), name: "Iceland"),
        .init(id: RegionID(raw: 301), name: "Chile – Santiago"),
        .init(id: RegionID(raw: 302), name: "Chile – Valparaíso"),
        .init(id: RegionID(raw: 570), name: nil),
    ])
    client.unread = [SeriesID(raw: 5): .transport]
    let index = SearchIndex(marks: try await client.profileMarks())
    #expect(index.search("valparaiso").map(\.entry.target) == [.region(RegionID(raw: 302))])
    #expect(index.search("chile").first?.entry.regions == [RegionID(raw: 301), RegionID(raw: 302)])
    let capitals = index.search("reykjavik").map(\.entry)
    #expect(capitals.map(\.context) == ["World Heritage Sites", "World Capitals"],
            "the series that was not read has no objects to find")
    #expect(capitals.first?.target == .object(SeriesItem(series: SeriesID(raw: 22), item: 7)))
    #expect(SearchIndex(marks: try await client.profileMarks(), objects: false).search("reykjavik").isEmpty)
}

// -- the list of series, typed --------------------------------------------------------------

@Test func theListOfSeriesIsTypedFromTheSevenRecordedKeys() async throws {
    let (c, _) = client(["series/get-list": #"""
        {"result":"OK","data":[
          {"id":22,"name":"World Heritage Sites","count":1273,"icon":"whs.svg","new_icon":"whs2.svg","label":true,"new":0},
          {"id":"1","name":"World Capitals","count":"211","label":1,"new":true}]}
        """#])
    let index = try await c.seriesIndex()
    #expect(index.ids == [SeriesID(raw: 22), SeriesID(raw: 1)])
    let whs = try #require(index[SeriesID(raw: 22)])
    #expect(whs.name == "World Heritage Sites" && whs.count == 1273 && whs.icon == "whs.svg")
    #expect(whs.newIcon == "whs2.svg" && whs.label == true && whs.new == 0)
    let capitals = index.rows[1]
    #expect(capitals.count == nil && capitals.icon == nil && capitals.label == nil && capitals.new == nil,
            "a field of another type is left out, not converted")
    #expect(capitals.raw["count"] == .string(JSONString("211")), "and is still in the row as it came")
}

@Test(arguments: [
    #"{"result":"OK"}"#,
    #"{"result":"OK","data":[]}"#,
    #"{"result":"OK","data":{"22":{"name":"x"}}}"#,
    #"{"result":"OK","data":[{"name":"no id"}]}"#,
    #"{"result":"OK","data":[{"id":22}]}"#,
    #"{"result":"OK","data":[{"id":22,"name":"a"},{"id":22,"name":"b"}]}"#,
])
func aListOfSeriesThatIsNotOneIsUnprovenAndNeverEmpty(reply: String) async {
    let (c, _) = client(["series/get-list": reply])
    do {
        _ = try await c.seriesIndex()
        Issue.record("a list of series from \(reply)")
    } catch {
        #expect(error.kind == .unproven && error.action == "series/get-list")
        #expect(!error.message.contains("no id"), "nothing of the answer is quoted")
    }
}

// -- the snapshot -----------------------------------------------------------------------------

@Test func aSnapshotReadBackIsTheSameMarksWithTheirTimeAndTheirAccount() async throws {
    var client = threeSeries()
    client.unread = [SeriesID(raw: 5): .transport]
    let now = Date(timeIntervalSince1970: 1_796_800_000.75)
    let snapshot = try await client.marksSnapshot(for: AccountID(raw: 5), now: now)
    let data = try snapshot.encoded()
    let back = try MarksSnapshot(decoding: data)
    #expect(back == snapshot)
    #expect(back.readAt == Date(timeIntervalSince1970: 1_796_800_000))
    #expect(back.matches(AccountID(raw: 5)) && !back.matches(AccountID(raw: 6)))
    #expect(back.marks.marks(of: SeriesID(raw: 5))?.state == .notRead(.transport),
            "unread stays unread on disk")
    #expect(back.marks.regions.contains(RegionID(raw: 570)) && back.marks.regionNames[RegionID(raw: 570)] == nil)
    #expect(back.age(at: Date(timeIntervalSince1970: 1_796_800_060)) == 60)
    #expect(back.age(at: Date(timeIntervalSince1970: 1_796_000_000)) == 0, "a clock set back")
    #expect(try snapshot.encoded() == data, "the same marks, the same bytes")
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains(#""items":[[7,"Reykjavik"]]"#) && text.contains(#""not_read":"transport""#))
}

@Test func aSnapshotWithoutTheListOfSeriesSaysSo() throws {
    let marks = ProfileMarks(visitedRegions: [], regions: [], regionNames: [:], series: .notRead(.transport))
    let snapshot = MarksSnapshot(account: AccountID(raw: 5), readAt: Date(timeIntervalSince1970: 10), marks: marks)
    #expect(try MarksSnapshot(decoding: try snapshot.encoded()).marks.series == .notRead(.transport))
}

@Test(arguments: [
    "not json",
    #"{"format":2,"account":5,"read_at":1,"visited_regions":[],"regions":[],"series":[]}"#,
    #"{"format":1,"account":5,"read_at":1,"visited_regions":[],"regions":[]}"#,
    #"{"format":1,"account":5,"read_at":1,"visited_regions":[],"regions":[],"series":[{"id":1,"name":"a"}]}"#,
    #"{"format":1,"account":5,"read_at":1,"visited_regions":[],"regions":[],"series":[{"id":1,"name":"a","ticked":[1]}]}"#,
    #"{"format":1,"account":5,"read_at":1,"visited_regions":[],"regions":[],"series":[{"id":1,"name":"a","not_read":"sunspots"}]}"#,
    #"{"format":1,"account":5,"read_at":1,"visited_regions":[],"regions":[{"id":1},{"id":1}],"series":[]}"#,
    #"{"format":1,"read_at":1,"visited_regions":[],"regions":[],"series":[]}"#,
])
func aFileThatIsNotASnapshotIsNotShownAsAProfile(text: String) {
    #expect(throws: MarksSnapshot.Unreadable.self) {
        try MarksSnapshot(decoding: Data(text.utf8))
    }
}
