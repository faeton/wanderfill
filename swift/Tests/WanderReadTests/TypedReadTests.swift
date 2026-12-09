import Foundation
import Testing
@testable import WanderModel
@testable import WanderRead

/// Records what would have been sent and answers with whatever is queued, as the Python
/// suite's `FakeTransport` does.
final class FakeTransport: ReadTransporting, @unchecked Sendable {
    let lang = "en"
    private let lock = NSLock()
    private var replies: [String: JSONValue]
    private var log: [ReadEndpoint] = []
    private var inFlight = 0
    private(set) var mostAtOnce = 0
    var delay: Duration?

    init(_ replies: [String: String] = [:]) {
        self.replies = replies.mapValues { try! JSONParser.parse($0) }
    }

    var sent: [ReadEndpoint] { lock.withLock { log } }

    func send(_ endpoint: ReadEndpoint) async throws(ReadError) -> JSONValue {
        lock.withLock {
            log.append(endpoint)
            inFlight += 1
            mostAtOnce = max(mostAtOnce, inFlight)
        }
        if let delay { try? await Task.sleep(for: delay) }
        let reply = lock.withLock {
            inFlight -= 1
            return replies[endpoint.action] ?? (try! JSONParser.parse(#"{"result": "OK"}"#))
        }
        if case .object(let o) = reply, o["result"] == .string(JSONString("ERROR")) {
            throw .api(endpoint.action, o["result_description"].map(Py.str) ?? "")
        }
        return reply
    }
}

func client(_ replies: [String: String]) -> (LiveReadClient, FakeTransport) {
    let t = FakeTransport(replies)
    return (LiveReadClient(reads: Reads(transport: t)), t)
}

// -- the typed reads an app is handed -----------------------------------------------------

@Test func whoamiNamesTheAccountAndKeepsTheAnswer() async throws {
    let (c, t) = client(["user/status-quick": #"{"result":"OK","uid":"5","messages":2}"#])
    let account = try await c.whoami()
    #expect(account.id == AccountID(raw: 5) && account.raw["messages"] == .int(2))
    #expect(t.sent == [.statusQuick], "status-quick, not status, which has no account id")
}

@Test func whoamiWithNoAccountIdIsAnError() async {
    let (c, _) = client(["user/status-quick": #"{"result":"OK","status":1,"admin":0}"#])
    do {
        _ = try await c.whoami()
        Issue.record("an account with no id")
    } catch {
        #expect(error.kind == .api)
        #expect(error.message == "user/status-quick: no account id in response")
    }
}

@Test func theCatalogueIsByIdAndANameIsNeverMadeUp() async throws {
    let (c, _) = client(["regions/get-regions-list-2":
        #"{"data":{"181":{"name":"Iceland"},"570":{"region_name":"Somewhere"},"7":{}}}"#])
    let catalogue = try await c.regionCatalogue()
    #expect(catalogue.count == 3)
    #expect(catalogue[RegionID(raw: 181)]?.name == "Iceland")
    #expect(catalogue[RegionID(raw: 570)]?.name == "Somewhere")
    #expect(catalogue[RegionID(raw: 7)]?.name == nil)
}

@Test func visitedIdsAreStrict() async throws {
    let (c, _) = client(["maps/get-visited-regions-ids-simple": #"{"ids":[181,"570"]}"#,
                         "maps/get-visited-dare-ids-simple": #"{"result":"OK"}"#])
    #expect(try await c.visitedRegionIDs() == [RegionID(raw: 181), RegionID(raw: 570)])
    do {
        _ = try await c.visitedDareIDs()
        Issue.record("a reply without its list read as an empty one")
    } catch {
        #expect(error.kind == .unproven)
        #expect(error.message == "maps/get-visited-dare-ids-simple: the answer has no 'ids' list "
                + "to check against: {'result': 'OK'}")
    }
}

/// `test_visits_for_region_returns_trip_owned_visits_too`, and the four date shapes.
@Test func everyVisitOfARegionTripOwnedOnesToo() async throws {
    let rows = """
    {"data":[
     {"id":1,"quality":5,"trip_id":null,"year_from":2015,"month_from":3,"day_from":4,
      "year_to":2016,"month_to":11,"day_to":20},
     {"id":2,"quality":3,"trip_id":78,"year_from":2013,"month_from":null,"day_from":null,
      "year_to":2013,"month_to":null,"day_to":null},
     {"id":3,"quality":1,"trip_id":null,"year_from":null,"month_from":null,"day_from":null,
      "year_to":null,"month_to":null,"day_to":null},
     {"id":4,"quality":3,"trip_id":null,"year_from":0,"month_from":null,"day_from":null,
      "year_to":0,"month_to":null,"day_to":null}]}
    """
    let (c, t) = client(["quickEnter/get-visits-to-region": rows])
    let visits = try await c.visits(in: RegionID(raw: 12))
    #expect(t.sent == [.visitsToRegion(12)])
    #expect(visits.map(\.id.raw) == [1, 2, 3, 4])
    #expect(visits[0].from == .day(Day(2015, 3, 4)) && visits[0].to == .day(Day(2016, 11, 20)))
    #expect(visits[1].from == .year(2013) && visits[1].trip == TripID(raw: 78),
            "a year only is not undated, and a trip-owned visit counts")
    #expect(visits[2].from == .absent && !visits[2].quality.marksRegion, "a transit, no dates")
    #expect(visits[3].from == .absent, "a year of 0 is no date")
}

@Test func aVisitRowWithAFieldMissingIsNotReadAsProof() async {
    let (c, _) = client(["quickEnter/get-visits-to-region": #"{"data":[{"id":1,"quality":3}]}"#])
    do {
        _ = try await c.visits(in: RegionID(raw: 12))
        Issue.record("a row with no dates read as an undated visit")
    } catch {
        #expect(error.kind == .unproven)
        #expect(error.message.hasPrefix("quickEnter/get-visits-to-region: region 12 has a visit "
                                        + "that cannot be read: it has no trip_id, year_from"))
    }
}

@Test func tripsOfAYear() async throws {
    let (c, t) = client(["trips/get-trips-for-year-app": """
    {"statistics":{"n":2},"trips":[
     {"id":78,"date_from":"2024-03-03","date_to":"2024-03-05","description":"",
      "regions":[{"id":181},{"region":570}]},
     {"id":"79","date_from":null,"date_to":"March","year":2024,"regions":[]}]}
    """])
    let year = try await c.trips(year: 2024)
    #expect(t.sent == [.tripsForYear(2024)])
    #expect(year.trips.map(\.id.raw) == [78, 79])
    #expect(year.trips[0].from.day == Day(2024, 3, 3))
    #expect(year.trips[0].regions.map(\.raw) == [181, 570])
    #expect(year.trips[1].from == .absent)
    #expect(year.trips[1].to == .unreadable(.string(JSONString("March"))), "not read as no date")
    #expect(year.raw["statistics"] != nil)
}

@Test func aListingThatWasNotReadIsNotAnEmptyOne() async {
    let (c, _) = client(["trips/get-trips-for-year-app": #"{"result":"OK"}"#])
    do {
        _ = try await c.trips(year: 2024)
        Issue.record("no trips list, and no error")
    } catch {
        #expect(error.kind == .unproven)
    }
}

@Test func oneSeriesItsItemsAndWhatIsTicked() async throws {
    let (c, t) = client(["V2/": """
    {"title":"World Capitals","score":1,"max":211,
     "items2":[{"id":7,"name":"Reykjavik","description":"<p>A capital.</p>","link":" "},
               {"id":"8","name":"Oslo"}],"visited":["7"]}
    """])
    let series = try await c.series(SeriesID(raw: 1))
    #expect(t.sent == [.seriesSingle(1, lang: "en")])
    #expect(series.title == "World Capitals" && series.items.map(\.id) == [7, 8])
    #expect(series.ticked == [7] && series.isTicked(7) && !series.isTicked(8))
    #expect(series.score == 1 && series.max == 211)
    #expect(series.items[0].description == "<p>A capital.</p>" && series.items[0].link == nil)
    #expect(series.items[1].description == nil)
}

@Test func aSeriesErrorQuotesNothingOfTheAnswer() async {
    let (c, _) = client(["V2/": #"{"title":"Secret Places","items2":[{"id":"x","name":"Hidden Cove"}]}"#])
    do {
        _ = try await c.series(SeriesID(raw: 22))
        Issue.record("an item with no id")
    } catch {
        #expect(error.message == "V2/ series 22: items2[0] is not an item with an 'id' that is a "
                + "number and a 'name' in text")
        #expect(!error.message.contains("Hidden") && !error.message.contains("Secret"))
    }
}

/// Every series' ticked count in one answer: `group=all`, as the site's Series page sends
/// it, with the series `series/get-list` leaves out kept.
@Test func everySeriesTickedCountInOneRead() async throws {
    let (c, t) = client(["series/get-series-with-group": """
    {"result":"OK","data":[
     {"id":22,"name":"World Heritage Sites","count":1273,"count2":1273,"score":12,"new":0},
     {"id":67,"name":"Culinary Delights","count":1234,"count2":1234,"score":3,"new":0},
     {"id":-1,"name":"Top of the tops - by series","count":3073,"count2":3073,"score":0},
     {"id":67,"name":"Culinary Delights","count":1234,"count2":1234,"score":3}]}
    """])
    let counts = try await c.seriesTickCounts()
    #expect(t.sent == [.seriesTickCounts])
    #expect(ReadEndpoint.seriesTickCounts.body == "group=all")
    #expect(counts.rows.map(\.id.raw) == [22, 67, -1])
    #expect(counts.ticked[SeriesID(raw: 22)] == 12 && counts.ticked[SeriesID(raw: -1)] == 0)
    #expect(counts.rows.first?.count == 1273)
}

@Test(arguments: [
    (#"{"result":"OK"}"#, "the answer has no 'data' list of series"),
    (#"{"result":"OK","data":[]}"#, "the answer lists no series"),
    (#"{"result":"OK","data":[{"id":1,"name":"Secret"}]}"#,
     "data[0] is not a series with a whole-number 'id' and 'score'"),
    (#"{"result":"OK","data":[{"id":"1","score":2}]}"#,
     "data[0] is not a series with a whole-number 'id' and 'score'"),
    (#"{"result":"OK","data":[{"id":1,"score":2},{"id":1,"score":3}]}"#,
     "data has series 1 twice, with two counts"),
])
func aTickedCountThatDidNotArriveIsNotZero(_ answer: String, _ message: String) async {
    let (c, _) = client(["series/get-series-with-group": answer])
    do {
        _ = try await c.seriesTickCounts()
        Issue.record("read as counts: \(answer)")
    } catch {
        #expect(error.kind == .unproven)
        #expect(error.message.hasSuffix(message), "\(error.message)")
        #expect(!error.message.contains("Secret"))
    }
}

/// The numbers are the profile page's own: read, never counted (AGENTS.md section 6b).
@Test func theNumbersOfAProfile() async throws {
    let (c, t) = client(["profile/get-profile-data": """
    {"data":{"atlas_count":137,"scores":{"score_un":"121","score_atlas":30,"score_nm":391,
     "score_unp":133,"rank_nm":-1,"rank_country":"","score_mqp":12,"score_kye":93,
     "score_yes":"240"}}}
    """])
    let n = try await c.profile(AccountID(raw: 5))
    #expect(t.sent == [.profile(5)])
    #expect((n.un, n.atlas, n.atlasTotal, n.nm) == (121, 30, 137, 391))
    #expect(n.rank == nil && n.countryRank == nil, "-1 is unranked, and empty is nothing")
    #expect(n.dare == 12 && n.kye == 93 && n.yes == 240 && n.tcc == nil)
    #expect(n.raw["atlas_count"] == .int(137))
}

@Test(arguments: [
    (#"{"data":{"atlas_count":137,"scores":{"score_un":1,"score_nm":2}}}"#,
     "profile/get-profile-data: no score_atlas in scores"),
    (#"{"data":{"scores":{"score_un":1,"score_atlas":2,"score_nm":3}}}"#,
     "profile/get-profile-data: no atlas_count beside the scores"),
    (#"{"data":{"atlas_count":137.9,"scores":{"score_un":1,"score_atlas":2,"score_nm":3}}}"#,
     "profile/get-profile-data: no atlas_count beside the scores"),
])
func aProfileWithoutAHeadlineNumberIsAnErrorAndNotAZero(reply: String, message: String) async {
    let (c, _) = client(["profile/get-profile-data": reply])
    do {
        _ = try await c.profile(AccountID(raw: 5))
        Issue.record("a number from nowhere")
    } catch {
        #expect(error.kind == .api && error.message == message)
    }
}

@Test func anErrorBodyIsAnErrorWithTheServersWords() async {
    let (c, _) = client(["user/status-quick":
        #"{"result":"ERROR","result_description":"Unauthorised."}"#])
    do {
        _ = try await c.whoami()
        Issue.record("an ERROR body read as an account")
    } catch {
        #expect(error.kind == .api && error.message == "user/status-quick: Unauthorised.")
        #expect(error.action == "user/status-quick")
    }
}

// -- the rules ----------------------------------------------------------------------------

/// R7, `test_region_at_always_sends_share_zero`: without `share=0` the geocoder publishes
/// the coordinate as the owner's live location. It is part of the endpoint and no caller
/// can leave it out or send another value.
@Test func theGeocoderAlwaysSendsShareZero() async throws {
    let t = FakeTransport()
    _ = try await Reads(transport: t).regionAt(lat: 64.1, lon: -21.9)
    #expect(t.sent == [.regionAt(lat: 64.1, lon: -21.9)])
    for endpoint in t.sent {
        #expect(endpoint.body == "lat=64.1&lng=-21.9&share=0")
        #expect(endpoint.fields.last?.0 == "share" && endpoint.fields.last?.1 == .int(0))
    }
}

/// The reads are a closed list, and none of its actions is a write: what `WRITE_HINTS`
/// matched in Python (section 5.5) is checked here on every case.
@Test func noReadEndpointIsAWrite() {
    let all: [ReadEndpoint] = [
        .status, .statusQuick, .settings, .profile(1), .regionsList, .megaregions, .slowApp,
        .visitedRegionIDs, .visitedDareIDs, .visitedCountryIDs, .regionsOfMega(1),
        .visitsToRegion(1), .regionAt(lat: 0, lon: 0), .kye, .tripsForYear(2024), .trip(1),
        .seriesList, .seriesTickCounts, .seriesSingle(1, lang: "en"),
    ]
    let hints = ["add-", "update", "new-", "delete", "set-", "toggle"]
    for endpoint in all {
        let tail = endpoint.action.split(separator: "/").last.map(String.init) ?? ""
        #expect(!hints.contains { tail.contains($0) }, "\(endpoint.action)")
        for (name, value) in endpoint.fields where name == "action" {
            #expect(!hints.contains { value.text.contains($0) }, "\(value.text)")
        }
    }
    #expect(Set(all.map(\.action)).count == 19)
}

@Test func theClientDoesNotPrintItsToken() throws {
    let c = try LiveReadClient(token: "synthetic-token-0001", wire: ScriptedNothing())
    #expect(!"\(c)".contains("synthetic") && !String(describing: c).contains("synthetic"))
    #expect(String(reflecting: c).contains("redacted"))
    do {
        _ = try LiveReadClient(token: "short", wire: ScriptedNothing())
        Issue.record("a token of five characters")
    } catch {
        #expect(error.kind == .auth && error.message == "no usable token; set NM_TOKEN")
    }
}

struct ScriptedNothing: Wire {
    func post(_ request: WireRequest) async -> WireAnswer { .failed("nothing") }
}

// -- several at once ----------------------------------------------------------------------

/// `READ_WORKERS`: bulk reads run four at a time, and come back in the order asked.
@Test func bulkReadsRunFourAtATimeInOrder() async throws {
    let t = FakeTransport(["quickEnter/get-visits-to-region": #"{"data":[]}"#])
    t.delay = .milliseconds(20)
    let got = try await Reads(transport: t).visitsForRegions(Array((1...13).reversed()))
    #expect(got.map(\.region) == Array(1...13))
    #expect(t.sent.count == 13)
    #expect(t.mostAtOnce == 4, "\(t.mostAtOnce) in flight")
}

/// Every item is asked for even after one fails, as Python's pool does, and the error is
/// the first by position.
@Test func aBulkReadThatFailsStillAsksForEveryItem() async {
    let t = FakeTransport(["quickEnter/get-regions": #"{"result":"OK"}"#])
    do {
        _ = try await Reads(transport: t).tcc()
        Issue.record("no tcc list, and no error")
    } catch {
        #expect(error.message == "quickEnter/get-regions: megaregion 0 answered with no 'tcc' list")
    }
    #expect(t.sent.count == 29)
}

// -- the cache ----------------------------------------------------------------------------

func tempRoot() -> String {
    NSTemporaryDirectory() + "wanderfill-cache-\(UUID().uuidString)"
}

/// `test_catalogue_is_read_once_then_served_from_disk`, `test_refresh_reads_the_catalogue_again`
@Test func theCatalogueIsReadOnceThenServedFromDisk() async throws {
    let root = tempRoot()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let t = FakeTransport(["regions/get-regions-list-2": #"{"data":{"7":{"id":7}}}"#])
    let reads = Reads(transport: t)
    for _ in 0..<2 {
        let got = try await CachedReads(live: reads, cache: ReadCache(root: root)).regions()
        #expect(got.map(\.id) == [7])
    }
    #expect(t.sent.count == 1)
    _ = try await CachedReads(live: reads, cache: ReadCache(root: root, refresh: true)).regions()
    #expect(t.sent.count == 2, "--refresh reads again")
    // And a client with no cache never reads one.
    _ = try await reads.regions()
    #expect(t.sent.count == 3)
}

/// `test_cache_files_are_private`: a dated record of where somebody was.
@Test func cacheFilesArePrivate() async throws {
    let root = tempRoot()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let t = FakeTransport(["quickEnter/get-visits-to-region": #"{"data":[]}"#])
    let summary = try JSONParser.parse(#"{"no_of_visits":0,"first_visited_in_year":null,"#
        + #""last_visited_in_year":null,"best_visit_quality":0}"#)
    _ = try await CachedReads(live: Reads(transport: t), cache: ReadCache(root: root))
        .visitsForRegions([10], summaries: [10: summary], account: 5)
    let attributes = try FileManager.default.attributesOfItem(atPath: root + "/visits-5.json")
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    let left = try FileManager.default.contentsOfDirectory(atPath: root)
    #expect(left == ["visits-5.json"], "no draft left beside it: \(left)")
}

/// `test_an_old_catalogue_is_not_served`
@Test func anOldCatalogueIsNotServed() async throws {
    let root = tempRoot()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let t = FakeTransport(["regions/get-regions-list-2": #"{"data":{"7":{"id":7}}}"#])
    let reads = Reads(transport: t)
    let then = ReadCache(root: root, nowISO: { "2026-01-01T00:00:00+00:00" })
    _ = try await CachedReads(live: reads, cache: then).regions()
    let soon = ReadCache(root: root, nowISO: { "2026-01-30T23:00:00+00:00" })
    _ = try await CachedReads(live: reads, cache: soon).regions()
    #expect(t.sent.count == 1 && soon.servedCatalogue)
    #expect(soon.notes == ["region catalogue from cache (29 days old; --refresh re-reads)"])
    let later = ReadCache(root: root, nowISO: { "2026-01-31T01:00:00+00:00" })
    _ = try await CachedReads(live: reads, cache: later).regions()
    #expect(t.sent.count == 2 && !later.servedCatalogue)
}

@Test func savedTimesAreReadAndWrittenAsPythonWritesThem() {
    for text in ["2026-01-01T00:00:00+00:00", "2026-12-08T22:11:05.123456+00:00",
                 "2024-02-29T23:59:59+02:00", "1999-12-31T00:00:00.000001-05:30"] {
        #expect(Stamp.parse(text)?.iso == text, "\(text)")
    }
    #expect(Stamp.parse("2026-01-01T00:00:00Z")?.iso == "2026-01-01T00:00:00+00:00")
    #expect(Stamp.parse("2026-01-01T02:00:00+02:00")?.micros
            == Stamp.parse("2026-01-01T00:00:00+00:00")?.micros)
    for bad in ["yesterday", "2026-01-01T00:00:00", "2026-02-30T00:00:00+00:00", "x", ""] {
        #expect(Stamp.parse(bad) == nil, "\(bad): a naive or damaged time is a miss")
    }
}

/// `test_visit_signature_ignores_quality_and_trip`
@Test func aVisitsSignatureIgnoresQualityAndTrip() {
    func visit(_ id: Int, _ quality: Int, _ trip: Int?, from: VisitEnd = .year(2013)) -> Visit {
        Visit(id: VisitID(raw: id), region: RegionID(raw: 12), from: from, to: .year(2013),
              quality: StoredQuality(raw: quality), trip: trip.map(TripID.init(raw:)))
    }
    #expect(visit(1, 3, nil).signature == visit(2, 5, 78).signature)
    #expect(visit(1, 3, nil).signature != visit(1, 3, nil, from: .absent).signature)
    #expect(visit(1, 3, nil).signature != visit(1, 3, nil, from: .day(Day(2013, 1, 1))).signature)
}
