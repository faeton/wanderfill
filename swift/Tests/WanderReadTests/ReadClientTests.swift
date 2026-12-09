import Testing
import WanderModel
import WanderRead

/// The read API as an app sees it: only what is `public`, so this file is also the proof
/// that a client answering from memory can be written outside the module, with no network
/// and no transport (docs/swift-rebuild.md, section 4.2).
struct MemoryClient: ReadClient {
    var account = Account(id: AccountID(raw: 5))
    var catalogue = RegionCatalogue([
        .init(id: RegionID(raw: 181), name: "Iceland"),
        .init(id: RegionID(raw: 570), name: nil),
    ])
    var visited: Set<RegionID>? = [RegionID(raw: 181)]

    func whoami() async throws(ReadError) -> Account { account }
    func regionCatalogue() async throws(ReadError) -> RegionCatalogue { catalogue }
    func visitedRegionIDs() async throws(ReadError) -> Set<RegionID> {
        // A list that did not arrive is an error, never an empty set.
        guard let visited else {
            throw .unproven("maps/get-visited-regions-ids-simple",
                            "the answer has no 'ids' list to check against: {'result': 'OK'}")
        }
        return visited
    }
    func visitedDareIDs() async throws(ReadError) -> Set<DareID> { [DareID(raw: 1142)] }
    func visits(in region: RegionID) async throws(ReadError) -> [Visit] {
        [Visit(id: VisitID(raw: 1), region: region, from: .year(2013), to: .year(2013),
               quality: StoredQuality(raw: 1), trip: nil)]
    }
    func trips(year: Int) async throws(ReadError) -> TripsOfYear {
        TripsOfYear(year: year, trips: [
            .init(id: TripID(raw: 78), from: .day(Day(year, 3, 3)), to: .absent,
                  regions: [RegionID(raw: 181)]),
        ])
    }
    var index: [SeriesIndex.Row]? = [.init(id: SeriesID(raw: 1), name: "World Capitals", count: 211)]
    /// Series that do not arrive, and why.
    var unread: [SeriesID: ReadError.Kind] = [:]

    func seriesIndex() async throws(ReadError) -> SeriesIndex {
        guard let index else { throw .unproven("series/get-list", "the answer has no 'data' list of series") }
        return SeriesIndex(rows: index)
    }
    func seriesTickCounts() async throws(ReadError) -> SeriesTickCounts {
        SeriesTickCounts(rows: [.init(id: SeriesID(raw: 1), name: "World Capitals", count: 211,
                                      ticked: 1)])
    }
    func series(_ id: SeriesID) async throws(ReadError) -> Series {
        if let kind = unread[id] { throw ReadError(kind, "V2/ series \(id.raw): no answer") }
        return Series(id: id, title: "World Capitals", items: [.init(id: 7, name: "Reykjavik")],
               ticked: [7], score: 1, max: 211)
    }
    func profile(_ account: AccountID) async throws(ReadError) -> ProfileNumbers {
        ProfileNumbers(un: 121, atlas: 30, atlasTotal: 137, nm: 391, rank: nil)
    }
}

@Test func aClientCanAnswerFromMemory() async throws {
    let client: any ReadClient = MemoryClient()
    #expect(try await client.whoami().id == AccountID(raw: 5))
    let catalogue = try await client.regionCatalogue()
    #expect(catalogue.count == 2 && catalogue.contains(RegionID(raw: 570)))
    #expect(catalogue[RegionID(raw: 570)]?.name == nil, "no name is not a made-up one")
    #expect(catalogue.sorted.map(\.id.raw) == [181, 570])
    #expect(try await client.visitedRegionIDs() == [RegionID(raw: 181)])
    let visit = try await client.visits(in: RegionID(raw: 181))[0]
    #expect(visit.from.iso == "2013" && !visit.quality.marksRegion, "a transit, a year only")
    let trip = try await client.trips(year: 2024).trips[0]
    #expect(trip.from.day == Day(2024, 3, 3) && trip.to == .absent)
    #expect(try await client.series(SeriesID(raw: 1)).isTicked(7))
    let numbers = try await client.profile(AccountID(raw: 5))
    #expect(numbers.rank == nil && numbers.atlasTotal == 137 && ProfileNumbers.unTotal == 193)
}

@Test func aListThatDidNotArriveIsAnErrorAndNotAnEmptyOne() async {
    var client = MemoryClient()
    client.visited = nil
    await #expect(throws: ReadError.self) { try await client.visitedRegionIDs() }
    do {
        _ = try await client.visitedRegionIDs()
    } catch {
        #expect(error.kind == .unproven && error.pythonType == "VerificationFailed")
        #expect(error.action == "maps/get-visited-regions-ids-simple")
        #expect(error.description.hasPrefix("maps/get-visited-regions-ids-simple: the answer has no"))
    }
}

/// An id of one namespace is not an id of another: region 570 and quadrant 570 are both
/// real and unrelated (AGENTS.md section 7).
@Test func idsOfDifferentListsAreDifferentTypes() {
    let region: Any = RegionID(raw: 570), quadrant: Any = QuadrantID(raw: 570)
    #expect(!(region is QuadrantID) && !(quadrant is RegionID))
}
