import Foundation
import WanderModel

/// Now and today, so that a test can fix them.
package struct ReadClock: Sendable {
    /// `datetime.now(timezone.utc).isoformat()`
    package var nowISO: @Sendable () -> String
    /// `date.today()`: the local day.
    package var today: @Sendable () -> Day

    package init(nowISO: @escaping @Sendable () -> String, today: @escaping @Sendable () -> Day) {
        self.nowISO = nowISO
        self.today = today
    }

    package static let system = ReadClock(nowISO: PythonClock.utcNowISO, today: {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return Day(c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    })
}

/// Bulk reads run this many at a time (`READ_WORKERS`). On a slow link the cost is
/// round-trip latency, so four in flight is roughly four times faster. A write never
/// comes through here: there is none in this module.
let readWorkers = 4

/// What the server scores a country that is marked visited and carries no year
/// (`UNDATED_YES`). Measured on one profile across a batch run, not a documented rule.
package let undatedYes = 8

/// `yes_delta`: points YES would move if a country scoring `current` were dated to
/// `year`. Negative is a gain. Compute this; do not apply a rule of thumb: the break-even
/// moves every January.
package func yesDelta(current: Int, year: Int, today: Day) -> Int {
    (year >= today.year - 1 ? 0 : today.year - year) - current
}

/// One country's YES, recomputed from live region years (`yes_scores`). A cross-check,
/// not the number on the ranking board.
package struct YesScore: Sendable, Equatable {
    package let countryID: JSONValue
    package let country: JSONValue
    package let lastYear: Int?
    package let yes: Int
    package let visited: Bool
    package let undated: Bool
}

/// The reads of `api/client.py`, as Python makes them: the same requests in the same
/// order, the same leniency where Python is lenient and the same refusals where it is
/// strict. Always live: there is no cache here (`CachedReads` is another type).
///
/// `package`: the command line and the planner use it, and an app cannot. What an app
/// gets is `ReadClient`.
package struct Reads: Sendable {
    let t: any ReadTransporting
    let clock: ReadClock
    /// The token, kept out of the words of an error.
    let redact: @Sendable (String) -> String
    /// `progress(label, done, total)` for the bulk reads; the command line throttles it.
    package var progress: (@Sendable (String, Int, Int) -> Void)?

    init(transport: any ReadTransporting, clock: ReadClock = .system,
         redact: @escaping @Sendable (String) -> String = { $0 }) {
        self.t = transport
        self.clock = clock
        self.redact = redact
    }

    // -- several at once ------------------------------------------------------------------

    /// `_many`: `fn` over `items`, four at a time, the results in the order of the items.
    /// Every item is asked for, also after one has failed, as a pool would; the error
    /// thrown is then the first by position.
    func many<Item: Sendable, Out: Sendable>(
        _ label: String, _ items: [Item],
        _ fn: @escaping @Sendable (Item) async throws(ReadError) -> Out
    ) async throws(ReadError) -> [Out] {
        var results = [Result<Out, ReadError>?](repeating: nil, count: items.count)
        let progress = self.progress
        var done = 0
        await withTaskGroup(of: (Int, Result<Out, ReadError>).self) { group in
            var next = 0
            func add() {
                guard next < items.count else { return }
                let i = next
                let item = items[i]
                next += 1
                group.addTask {
                    do throws(ReadError) {
                        return (i, .success(try await fn(item)))
                    } catch {
                        return (i, .failure(error))
                    }
                }
            }
            for _ in 0..<readWorkers { add() }
            for await (i, result) in group {
                results[i] = result
                done += 1
                progress?(label, done, items.count)
                add()
            }
        }
        var out: [Out] = []
        out.reserveCapacity(items.count)
        for r in results {
            switch r! {
            case .success(let v): out.append(v)
            case .failure(let e): throw e
            }
        }
        return out
    }

    // -- who ------------------------------------------------------------------------------

    package func status() async throws(ReadError) -> JSONValue { try await t.send(.status) }

    /// `user/status-quick`: like `status`, and it has the uid.
    package func statusQuick() async throws(ReadError) -> JSONValue {
        try await t.send(.statusQuick)
    }

    /// `user/get-settings`: the profile's settings, the declared home regions among them.
    package func settings() async throws(ReadError) -> JSONValue { try await t.send(.settings) }

    /// `profile/get-profile-data`: `data` of the answer.
    package func profile(_ id: Int) async throws(ReadError) -> JSONValue {
        let action = ReadEndpoint.profile(id).action
        guard case .object(let o) = try await t.send(.profile(id)), let data = o["data"] else {
            throw .malformed(action, "the answer has no 'data'")
        }
        return data
    }

    /// The uid a plan is bound to.
    package func accountID() async throws(ReadError) -> Int {
        try Self.accountID(in: try await statusQuick())
    }

    static func accountID(in status: JSONValue) throws(ReadError) -> Int {
        let action = ReadEndpoint.statusQuick.action
        guard case .object(let s) = status else {
            throw .malformed(action, "the answer is not an object")
        }
        for key in ["uid", "user_id", "id"] {
            if let v = s[key] {
                guard let id = PyInt.int(v) else {
                    throw .malformed(action, "'\(key)' is not a number")
                }
                return id
            }
        }
        throw .api(action, "no account id in response")
    }

    /// The home regions the owner declared, if any. A hint and not a fact: confirm it
    /// with the person before using it.
    package func homeRegions() async throws(ReadError) -> [Int] {
        let action = ReadEndpoint.settings.action
        guard case .object(let s) = try await settings() else {
            throw .malformed(action, "the answer is not an object")
        }
        var out: [Int] = []
        for key in ["homebase", "homebase2"] {
            guard let v = s[key], Py.truthy(v) else { continue }
            guard let id = PyInt.int(v) else { throw .malformed(action, "'\(key)' is not a number") }
            out.append(id)
        }
        return out
    }

    // -- the catalogue --------------------------------------------------------------------

    /// The live catalogue, by id, in the server's order.
    package func regions() async throws(ReadError) -> [(id: Int, row: JSONValue)] {
        let action = ReadEndpoint.regionsList.action
        guard case .object(let o) = try await t.send(.regionsList), let data = o["data"] else {
            throw .malformed(action, "the answer has no 'data'")
        }
        return try Self.catalogue(data, action)
    }

    /// `{int(k): v for k, v in data.items()}`
    static func catalogue(_ data: JSONValue, _ action: String)
        throws(ReadError) -> [(id: Int, row: JSONValue)]
    {
        guard case .object(let rows) = data else {
            throw .malformed(action, "'data' is not an object of regions by id")
        }
        var out: [(id: Int, row: JSONValue)] = []
        var at: [Int: Int] = [:]
        for e in rows.entries {
            guard let text = e.key.string, let id = PyInt.parse(text) else {
                throw .malformed(action, "a region's id is not a number")
            }
            if let i = at[id] {
                out[i].row = e.value
            } else {
                at[id] = out.count
                out.append((id, e.value))
            }
        }
        return out
    }

    package func megaregions() async throws(ReadError) -> JSONValue {
        try await t.send(.megaregions)
    }

    /// `slow/get-slow-app`: the 196 SLOW/YES countries. Each row's `yes` is renamed
    /// `yes_stored`, because it is batch-computed and lags the writes.
    package func countries() async throws(ReadError) -> [JSONValue] {
        let action = ReadEndpoint.slowApp.action
        guard case .object(let o) = try await t.send(.slowApp), let slow = o["slow"] else {
            throw .malformed(action, "the answer has no 'slow'")
        }
        guard case .array(let rows) = slow else {
            throw .malformed(action, "'slow' is not a list")
        }
        var out: [JSONValue] = []
        for row in rows {
            switch row {
            case .object(var r):
                if let yes = r["yes"] {
                    r["yes"] = nil
                    r["yes_stored"] = yes
                }
                out.append(.object(r))
            case .array(let a) where !a.contains(where: { Py.eq($0, .string(JSONString("yes"))) }):
                out.append(row)
            case .string(let s) where !(s.string ?? "").contains("yes"):
                out.append(row)
            default:
                throw .malformed(action, "a row of 'slow' is not an object")
            }
        }
        return out
    }

    /// `yes_scores`: YES per country, computed from live region years. A cross-check
    /// only: where it disagrees with the stored field the server is usually right.
    package func yesScores(today: Day? = nil, undated: Int = undatedYes)
        async throws(ReadError) -> [YesScore]
    {
        let today = today ?? clock.today()
        let settingsAction = ReadEndpoint.settings.action
        guard case .object(let s) = try await settings() else {
            throw .malformed(settingsAction, "the answer is not an object")
        }
        guard let born = s["date_of_birth"], Py.truthy(born) else {
            throw .api(settingsAction, "no date_of_birth; YES needs an age")
        }
        guard case .string(let bornText) = born,
              let birth = try? Day.fromisoformat(bornText)
        else { throw .malformed(settingsAction, "date_of_birth is not a date") }
        let age = today.year - birth.year
            - ((today.month, today.day) < (birth.month, birth.day) ? 1 : 0)

        let action = ReadEndpoint.slowApp.action
        let rows = try await countries()
        var byFlag: [JSONValue: JSONObject] = [:]
        var objects: [JSONObject] = []
        for row in rows {
            guard case .object(let r) = row, let flag = r["flag"] else {
                throw .malformed(action, "a country has no 'flag'")
            }
            byFlag[flag] = r
            objects.append(r)
        }
        var last: [JSONValue: Int] = [:]
        for (_, reg) in try await regionYears() {
            guard case .object(let r) = reg else {
                throw .malformed(ReadEndpoint.regionsOfMega(0).action, "a region is not an object")
            }
            func country(_ key: String) -> JSONObject? {
                guard let c = byFlag[r[key] ?? .null], c.count > 0 else { return nil }
                return c
            }
            guard let c = country("flag1") ?? country("flag2"),
                  let year = r["last_visited_in_year"], Py.truthy(year) else { continue }
            guard let cid = c["country_id"] else {
                throw .malformed(action, "a country has no 'country_id'")
            }
            guard let y = PyInt.int(year) else {
                throw .malformed(ReadEndpoint.regionsOfMega(0).action,
                                 "last_visited_in_year is not a number")
            }
            last[cid] = max(last[cid] ?? 0, y)
        }
        var out: [YesScore] = []
        var at: [JSONValue: Int] = [:]
        for r in objects {
            guard let cid = r["country_id"], let name = r["country"] else {
                throw .malformed(action, "a country has no 'country_id' or no 'country'")
            }
            let year = last[cid].flatMap { $0 != 0 ? $0 : nil }
            let seen = Py.truthy(r["visited"] ?? .null)
            let score: Int
            if let year {
                score = year >= today.year - 1 ? 0 : today.year - year
            } else {
                score = seen ? undated : age
            }
            let row = YesScore(countryID: cid, country: name, lastYear: last[cid], yes: score,
                               visited: seen, undated: seen && year == nil)
            if let i = at[cid] {
                out[i] = row
            } else {
                at[cid] = out.count
                out.append(row)
            }
        }
        return out
    }

    // -- my state -------------------------------------------------------------------------

    /// `set(reply.get("ids", []))`: a list read leniently. A reply without the list is an
    /// empty one, **which is why nothing that draws a conclusion uses this**. No command
    /// of this port does: `export` reads strictly, as Python's does since 2026-12-09. It
    /// is here because Python's lenient reads still have callers there, and are recorded.
    func looseIDs(_ endpoint: ReadEndpoint) async throws(ReadError) -> [JSONValue] {
        let action = endpoint.action
        guard case .object(let o) = try await t.send(endpoint) else {
            throw .malformed(action, "the answer is not an object")
        }
        let items: [JSONValue]
        switch o["ids"] {
        case nil: items = []
        case .array(let a): items = a
        case .object(let d): items = d.entries.map { .string($0.key) }
        case .string(let s):
            items = s.codePointArray.map { .string(JSONString.from(codePoints: [$0])) }
        default: throw .malformed(action, "'ids' is not a list")
        }
        var out: [JSONValue] = []
        var ints = Set<Int>()
        for v in items {
            switch v {
            case .array, .object: throw .malformed(action, "'ids' holds something that is no id")
            case .int(let n):
                if ints.insert(n).inserted, !out.contains(where: { Py.eq($0, v) && $0 != v }) {
                    out.append(v)
                }
            default:
                if !out.contains(where: { Py.eq($0, v) }) { out.append(v) }
            }
        }
        return out
    }

    /// Region ids that count as visited, read leniently (`visited_region_ids()`).
    package func visitedRegionIDsLoose() async throws(ReadError) -> [JSONValue] {
        try await looseIDs(.visitedRegionIDs)
    }

    /// Region ids that count as visited, read as proof (`strict=True`): a reply with no
    /// `ids` list raises instead of reading as an empty profile.
    package func visitedRegionIDs() async throws(ReadError) -> Set<Int> {
        try await strictIDs(.visitedRegionIDs, "ids")
    }

    package func visitedDareIDsLoose() async throws(ReadError) -> [JSONValue] {
        try await looseIDs(.visitedDareIDs)
    }

    package func visitedCountryIDsLoose() async throws(ReadError) -> [JSONValue] {
        try await looseIDs(.visitedCountryIDs)
    }

    /// `region_years`: every region with the years it was first and last visited. 29
    /// requests, one for each megaregion, and the only live summary of a region there is.
    package func regionYears() async throws(ReadError) -> [(id: Int, row: JSONValue)] {
        let action = ReadEndpoint.regionsOfMega(0).action
        let t = self.t
        let perMega = try await many("region summaries", Array(0..<29)) { (mega: Int) async throws(ReadError) -> [JSONValue] in
            guard case .object(let o) = try await t.send(.regionsOfMega(mega)) else {
                throw .malformed(action, "the answer is not an object")
            }
            guard let data = o["data"], Py.truthy(data) else { return [] }
            guard case .object(let d) = data else {
                throw .malformed(action, "'data' is not an object")
            }
            guard let regions = d["regions"], Py.truthy(regions) else { return [] }
            guard case .array(let rows) = regions else {
                throw .malformed(action, "'regions' is not a list")
            }
            return rows
        }
        var out: [(id: Int, row: JSONValue)] = []
        var at: [Int: Int] = [:]
        for rows in perMega {
            for row in rows {
                guard case .object(let r) = row, let v = r["id"], let id = PyInt.int(v) else {
                    throw .malformed(action, "a region has no id that is a number")
                }
                if let i = at[id] {
                    out[i].row = row
                } else {
                    at[id] = out.count
                    out.append((id, row))
                }
            }
        }
        return out
    }

    /// Every visit of the region, standalone and trip-owned, read for display
    /// (`visits_for_region`).
    package func visitsForRegion(_ region: Int) async throws(ReadError) -> [Visit] {
        let action = ReadEndpoint.visitsToRegion(region).action
        guard case .object(let o) = try await t.send(.visitsToRegion(region)) else {
            throw .malformed(action, "the answer is not an object")
        }
        let rows: [JSONValue]
        switch o["data"] {
        case nil: rows = []
        case .array(let a): rows = a
        default: throw .malformed(action, "'data' is not a list")
        }
        var out: [Visit] = []
        for row in rows { out.append(try Parse.visit(row, region: region, action: action)) }
        return out
    }

    /// The rows of many regions, each read strictly, four at a time.
    func visitRows(_ regions: [Int]) async throws(ReadError) -> [[JSONValue]] {
        let me = self
        return try await many("visit records", regions) { (region: Int) async throws(ReadError) -> [JSONValue] in
            // A reply without its list is an error, never "no visits".
            try await me.strict(.visitsToRegion(region), "data")
        }
    }

    /// Every visit of many regions, live (`visits_for_regions` with no cache).
    package func visitsForRegions(_ regions: [Int])
        async throws(ReadError) -> [(region: Int, visits: [Visit])]
    {
        let wanted = Array(Set(regions)).sorted()
        let action = ReadEndpoint.visitsToRegion(0).action
        var out: [(region: Int, visits: [Visit])] = []
        for (region, rows) in zip(wanted, try await visitRows(wanted)) {
            var visits: [Visit] = []
            for row in rows { visits.append(try Parse.visit(row, region: region, action: action)) }
            out.append((region, visits))
        }
        return out
    }

    // -- geocoding ------------------------------------------------------------------------

    /// `location/get-region`, with `share=0` and no way to send anything else. The id it
    /// answers may no longer exist: validate it against the catalogue.
    package func regionAt(lat: Double, lon: Double) async throws(ReadError) -> JSONValue {
        try await t.send(.regionAt(lat: lat, lon: lon))
    }

    // -- reads that are proof -------------------------------------------------------------

    /// `_read`: an answer that is not JSON is unproven, not an error of another kind.
    func proof(_ action: String, _ endpoint: ReadEndpoint) async throws(ReadError) -> JSONValue {
        do {
            return try await t.send(endpoint)
        } catch where error.kind == .unreadable {
            throw .unproven(action, "the answer is not JSON (\(error.message))")
        } catch {
            throw error
        }
    }

    /// `_strict`: the list in `field`, or an error. A missing list is never an empty one.
    func strict(_ endpoint: ReadEndpoint, _ field: String) async throws(ReadError) -> [JSONValue] {
        let action = endpoint.action
        return try Parse.list(in: try await proof(action, endpoint), field, action, redact: redact)
    }

    func strictIDs(_ endpoint: ReadEndpoint, _ field: String) async throws(ReadError) -> Set<Int> {
        try Parse.strictIDs(endpoint.action, .array(try await strict(endpoint, field)))
    }

    /// `_visits_strict`: every visit of a region, each row complete, or an error.
    package func visitsStrict(_ region: Int) async throws(ReadError) -> [Visit] {
        let endpoint = ReadEndpoint.visitsToRegion(region)
        let rows = try await strict(endpoint, "data")
        for row in rows {
            if let why = Parse.rowProblem(row) {
                throw .unproven(endpoint.action,
                                "region \(region) has a visit that cannot be read: \(why)")
            }
        }
        var out: [Visit] = []
        for row in rows { out.append(try Parse.visit(row, region: region, action: endpoint.action)) }
        return out
    }

    /// `_dare_strict`
    package func visitedDareIDs() async throws(ReadError) -> Set<Int> {
        try await strictIDs(.visitedDareIDs, "ids")
    }

    /// The Know Your Earth grid as the server sent it: `visited`, `max`, `regions`.
    package func kye() async throws(ReadError) -> JSONValue { try await t.send(.kye) }

    /// The ticked KYE quadrants; a reply without the list raises.
    package func kyeTicked() async throws(ReadError) -> Set<Int> {
        try await strictIDs(.kye, "visited")
    }

    /// `tcc`: the TCC destinations that no region covers, by id. 29 requests. Strict,
    /// because the answer is proof: a reply without the list, or a row without its flag,
    /// raises. An empty list is a real answer: most megaregions have none.
    package func tcc() async throws(ReadError) -> [(id: Int, row: JSONObject)] {
        let action = ReadEndpoint.regionsOfMega(0).action
        let me = self
        let perMega = try await many("TCC lists", Array(0..<29)) { (mega: Int) async throws(ReadError) -> [JSONObject] in
            let reply = try await me.proof(action, .regionsOfMega(mega))
            guard case .object(let o) = reply, case .object(let data)? = o["data"],
                  case .array(let rows)? = data["tcc"]
            else { throw .unproven(action, "megaregion \(mega) answered with no 'tcc' list") }
            var out: [JSONObject] = []
            for row in rows {
                guard case .object(let r) = row, let v = r["visited"],
                      Py.eq(v, .int(0)) || Py.eq(v, .int(1))
                else {
                    throw .unproven(action, "megaregion \(mega) has a TCC row with no 0/1 'visited'")
                }
                out.append(r)
            }
            _ = try Parse.strictIDs(action, .array(out.map { $0["id"] ?? .null }))
            return out
        }
        var out: [(id: Int, row: JSONObject)] = []
        var at: [Int: Int] = [:]
        for rows in perMega {
            for r in rows {
                guard let id = PyInt.int(r["id"] ?? .null) else {
                    throw .malformed(action, "a TCC row has no id that is a number")
                }
                if let i = at[id] {
                    out[i].row = r
                } else {
                    at[id] = out.count
                    out.append((id, r))
                }
            }
        }
        return out
    }

    package func visitedTCCIDs() async throws(ReadError) -> Set<Int> {
        Set(try await tcc().filter { Py.eq($0.row["visited"] ?? .null, .int(1)) }.map(\.id))
    }

    // -- trips ----------------------------------------------------------------------------

    /// One year's listing, whole, each trip with a readable id (`trip_listing`, a year).
    package func tripsListed(year: Int) async throws(ReadError) -> [JSONValue] {
        let endpoint = ReadEndpoint.tripsForYear(year)
        let trips = try await strict(endpoint, "trips")
        _ = try Parse.strictIDs(endpoint.action, .array(trips.map { t in
            if case .object(let o) = t { return o["id"] ?? .null }
            return t
        }))
        return trips
    }

    /// `trip_listing`: the trips listed under each year from one date's to another's.
    /// Strict: a listing that was not read raises and is not an empty one.
    package func tripListing(from: String, to: String)
        async throws(ReadError) -> [(year: Int, trips: [JSONValue])]
    {
        let action = ReadEndpoint.tripsForYear(0).action
        guard let first = PyInt.parse(Parse.prefix(from, 4)),
              let last = PyInt.parse(Parse.prefix(to, 4))
        else { throw .malformed(action, "a span that does not start with a year") }
        var out: [(year: Int, trips: [JSONValue])] = []
        for year in stride(from: first, through: last, by: 1) {
            out.append((year, try await tripsListed(year: year)))
        }
        return out
    }

    package func tripsForYear(_ year: Int) async throws(ReadError) -> JSONValue {
        try await t.send(.tripsForYear(year))
    }

    package func trip(_ id: Int) async throws(ReadError) -> JSONValue { try await t.send(.trip(id)) }

    // -- series ---------------------------------------------------------------------------

    package func seriesList() async throws(ReadError) -> JSONValue { try await t.send(.seriesList) }

    package func seriesTickCounts() async throws(ReadError) -> JSONValue {
        try await t.send(.seriesTickCounts)
    }

    /// `series_tick_counts`: the counts as Python reads them, strictly and in its words.
    package func seriesTickCountsByID() async throws(ReadError) -> [Int: Int] {
        let action = ReadEndpoint.seriesTickCounts.action
        return try Parse.seriesTickCounts(action, try await proof(action, .seriesTickCounts))
    }

    /// One series as the legacy surface sends it: title, `items2`, `visited`, score.
    package func series(_ id: Int) async throws(ReadError) -> JSONValue {
        try await t.send(.seriesSingle(id, lang: t.lang))
    }

    /// The ticked ids of one series; a reply without the list raises, and is not quoted.
    package func seriesTicked(_ id: Int) async throws(ReadError) -> Set<Int> {
        let action = "V2/ series \(id)"
        return try Parse.seriesTicks(action, try await proof(action, .seriesSingle(id, lang: t.lang)))
    }

    // -- the snapshot ---------------------------------------------------------------------

    /// `snapshot`: everything needed to tell later whether a write did what was meant.
    /// Every list is read strictly: one that is missing raises, because read as an empty
    /// profile it makes drift pass. `regions == nil` reads every visited region's visits.
    /// Called a snapshot and not a backup: trips' own records, series, KYE and TCC are
    /// not in it, and nothing restores from it.
    package func snapshot(regions: [Int]? = nil, tcc: Bool = false)
        async throws(ReadError) -> JSONObject
    {
        let ids = try await visitedRegionIDs()
        let targets = Array(regions.map(Set.init) ?? ids).sorted()
        var snap = JSONObject()
        snap["account"] = .int(try await accountID())
        snap["taken_at"] = .string(JSONString(clock.nowISO()))
        snap["visited_regions"] = .array(ids.sorted().map(JSONValue.int))
        snap["visited_dare"] = .array(try await visitedDareIDs().sorted().map(JSONValue.int))
        var visits = JSONObject()
        for region in targets {
            visits[String(region)] = .array(try await visitsStrict(region).map { .object($0.wire) })
        }
        snap["visits"] = .object(visits)
        if tcc {
            snap["visited_tcc"] = .array(try await visitedTCCIDs().sorted().map(JSONValue.int))
        }
        return snap
    }
}

extension Visit {
    /// A visit as a snapshot holds it: `id`, `region`, `date_from`, `date_to`, `quality`,
    /// `trip_id`, the dates as `isoformat()` or null.
    package var wire: JSONObject {
        func iso(_ end: VisitEnd) -> JSONValue { end.iso.map { .string(JSONString($0)) } ?? .null }
        return JSONObject([
            ("id", .int(id.raw)), ("region", .int(region.raw)), ("date_from", iso(from)),
            ("date_to", iso(to)), ("quality", .int(quality.raw)),
            ("trip_id", trip.map { .int($0.raw) } ?? .null),
        ])
    }
}
