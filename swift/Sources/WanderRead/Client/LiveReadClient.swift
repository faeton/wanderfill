import WanderModel

/// The client that reads from NomadMania, with the token it was made with.
///
/// The token goes in and never comes out: nothing here returns it, prints it or puts it in
/// an error. It is sent in the `NMTOKEN` header of the modern API and in the `token` form
/// field of the legacy one, to `https://nomadmania.com` and nowhere else, and no redirect
/// is followed.
///
/// Always live. What a plan is made from, checked against or compared with is read
/// through this type and never through a cache.
public struct LiveReadClient: ReadClient, CustomStringConvertible {
    /// The reads as the Python package makes them, for the command line and the planner.
    package let reads: Reads
    package let traffic: Traffic

    /// `token` as the owner took it from their browser. Throws when it is too short to be
    /// one; whether the server accepts it is `whoami`'s to find out.
    public init(token: String, lang: String = "en") throws(ReadError) {
        try self.init(token: token, lang: lang, wire: URLSessionWire())
    }

    package init(token: String, lang: String = "en", wire: any Wire,
                 clock: ReadClock = .system) throws(ReadError) {
        let transport = try ReadTransport(token: token, lang: lang, wire: wire)
        traffic = transport.traffic
        reads = Reads(transport: transport, clock: clock, redact: transport.redacted)
    }

    init(reads: Reads) {
        self.reads = reads
        traffic = Traffic()
    }

    public var description: String { "LiveReadClient(token: <redacted>)" }

    // -- ReadClient -----------------------------------------------------------------------

    public func whoami() async throws(ReadError) -> Account {
        let status = try await reads.statusQuick()
        let id = try Reads.accountID(in: status)
        guard case .object(let raw) = status else {
            throw .malformed(ReadEndpoint.statusQuick.action, "the answer is not an object")
        }
        return Account(id: AccountID(raw: id), raw: raw)
    }

    public func regionCatalogue() async throws(ReadError) -> RegionCatalogue {
        Typed.catalogue(try await reads.regions())
    }

    public func visitedRegionIDs() async throws(ReadError) -> Set<RegionID> {
        Set(try await reads.visitedRegionIDs().map(RegionID.init(raw:)))
    }

    public func visitedDareIDs() async throws(ReadError) -> Set<DareID> {
        Set(try await reads.visitedDareIDs().map(DareID.init(raw:)))
    }

    public func visits(in region: RegionID) async throws(ReadError) -> [Visit] {
        try await reads.visitsStrict(region.raw)
    }

    public func trips(year: Int) async throws(ReadError) -> TripsOfYear {
        let endpoint = ReadEndpoint.tripsForYear(year)
        let reply = try await reads.proof(endpoint.action, endpoint)
        let rows = try Parse.list(in: reply, "trips", endpoint.action, redact: reads.redact)
        guard case .object(let raw) = reply else {
            throw .malformed(endpoint.action, "the answer is not an object")
        }
        return try Typed.trips(year: year, rows, raw: raw, action: endpoint.action)
    }

    public func seriesIndex() async throws(ReadError) -> SeriesIndex {
        try Typed.seriesIndex(try await reads.proof(ReadEndpoint.seriesList.action, .seriesList))
    }

    public func seriesTickCounts() async throws(ReadError) -> SeriesTickCounts {
        try Typed.seriesTickCounts(try await reads.proof(
            ReadEndpoint.seriesTickCounts.action, .seriesTickCounts))
    }

    public func series(_ id: SeriesID) async throws(ReadError) -> Series {
        let action = "V2/ series \(id.raw)"
        return try Typed.series(id, try await reads.proof(
            action, .seriesSingle(id.raw, lang: reads.t.lang)), action: action)
    }

    public func profile(_ account: AccountID) async throws(ReadError) -> ProfileNumbers {
        try Typed.profile(try await reads.profile(account.raw))
    }
}

/// From what the server sent to the types of `ReadResults.swift`.
enum Typed {
    static func catalogue(_ rows: [(id: Int, row: JSONValue)]) -> RegionCatalogue {
        RegionCatalogue(rows.map { id, row in
            var raw = JSONObject()
            var name: String?
            if case .object(let o) = row {
                raw = o
                // `row.get("name") or row.get("region_name")`, where it is text.
                for key in ["name", "region_name"] {
                    if case .string(let s)? = o[key], !s.codePointArray.isEmpty {
                        name = Py.text(s)
                        break
                    }
                }
            }
            return RegionCatalogue.Region(id: RegionID(raw: id), name: name, raw: raw)
        })
    }

    static func statedDay(_ v: JSONValue?) -> StatedDay {
        switch v {
        case nil, .null?: return .absent
        case .string(let s)?:
            // `YYYY-MM-DD` and no other spelling of a day.
            if let day = try? Day.fromisoformat(s), day.description == s.string { return .day(day) }
            return .unreadable(v!)
        default: return .unreadable(v!)
        }
    }

    static func trips(year: Int, _ rows: [JSONValue], raw: JSONObject, action: String)
        throws(ReadError) -> TripsOfYear
    {
        var trips: [TripsOfYear.Trip] = []
        for row in rows {
            guard case .object(let t) = row, let id = Parse.whole(t["id"]) else {
                // `strict_ids`, for a row that is not a trip with a readable id.
                let shown: JSONValue
                if case .object(let t) = row { shown = t["id"] ?? .null } else { shown = row }
                throw .unproven(action, "the list holds \(Parse.quoted(shown, 60)), which is not an id")
            }
            var regions: [RegionID] = []
            if case .array(let members)? = t["regions"] {
                for m in members {
                    if case .object(let r) = m, let n = Parse.whole(r["id"] ?? r["region"]) {
                        regions.append(RegionID(raw: n))
                    } else if let n = Parse.whole(m) {
                        regions.append(RegionID(raw: n))
                    }
                }
            }
            var description = ""
            if case .string(let s)? = t["description"] { description = Py.text(s) }
            trips.append(.init(id: TripID(raw: id), from: statedDay(t["date_from"]),
                               to: statedDay(t["date_to"]), description: description,
                               regions: regions, raw: t))
        }
        return TripsOfYear(year: year, trips: trips, raw: raw)
    }

    /// `series/get-list`. Strict as every read of the protocol is: an answer without its
    /// list, with no series in it, or with a row that has no id or no name, throws. Read
    /// as "there are no series", it would show a profile with nothing ticked. The error
    /// quotes nothing of the answer.
    static func seriesIndex(_ data: JSONValue) throws(ReadError) -> SeriesIndex {
        let action = ReadEndpoint.seriesList.action
        guard case .object(let o) = data, case .array(let rows)? = o["data"] else {
            throw .unproven(action, "the answer has no 'data' list of series")
        }
        guard !rows.isEmpty else { throw .unproven(action, "the answer lists no series") }
        var out: [SeriesIndex.Row] = []
        var names: [Int: String] = [:]
        for (n, row) in rows.enumerated() {
            guard case .object(let r) = row, let id = Parse.whole(r["id"]),
                  case .string(let name)? = r["name"]
            else {
                throw .unproven(action, "data[\(n)] is not a series with an 'id' that is a "
                                + "number and a 'name' in text")
            }
            let text = replaced(name)
            if let had = names[id] {
                if had != text { throw .unproven(action, "data has series \(id) twice, with two names") }
                continue
            }
            names[id] = text
            func words(_ key: String) -> String? {
                if case .string(let s)? = r[key] { return replaced(s) }
                return nil
            }
            var label: Bool?
            if case .bool(let b)? = r["label"] { label = b }
            // `Parse.whole` takes `true` for 1, as Python's `int` does; `new` is a number.
            var new: Int?
            if case .int(let i)? = r["new"] { new = i }
            var count: Int?
            if case .int(let c)? = r["count"] { count = c }
            out.append(.init(id: SeriesID(raw: id), name: text, count: count, icon: words("icon"),
                             newIcon: words("new_icon"), label: label, new: new, raw: r))
        }
        return SeriesIndex(rows: out, raw: data)
    }

    /// `series/get-series-with-group`. Strict: an answer without its list, an empty one, a
    /// row without a whole-number `id` or `score`, or a series twice with two counts throws.
    /// Read as "nothing ticked", a lost count would keep an old list or skip a read. The
    /// error quotes nothing of the answer.
    static func seriesTickCounts(_ data: JSONValue) throws(ReadError) -> SeriesTickCounts {
        let action = ReadEndpoint.seriesTickCounts.action
        guard case .object(let o) = data, case .array(let rows)? = o["data"] else {
            throw .unproven(action, "the answer has no 'data' list of series")
        }
        guard !rows.isEmpty else { throw .unproven(action, "the answer lists no series") }
        var out: [SeriesTickCounts.Row] = []
        var seen: [Int: Int] = [:]
        for (n, row) in rows.enumerated() {
            guard case .object(let r) = row, case .int(let id)? = r["id"],
                  case .int(let score)? = r["score"], score >= 0
            else {
                throw .unproven(action, "data[\(n)] is not a series with a whole-number 'id' "
                                + "and 'score'")
            }
            if let had = seen[id] {
                if had != score { throw .unproven(action, "data has series \(id) twice, with two counts") }
                continue
            }
            seen[id] = score
            var name = ""
            if case .string(let s)? = r["name"] { name = replaced(s) }
            var count: Int?
            if case .int(let c)? = r["count"] { count = c }
            out.append(.init(id: SeriesID(raw: id), name: name, count: count, ticked: score))
        }
        return SeriesTickCounts(rows: out, raw: data)
    }

    /// `read_series` of `plan/review.py`: strict, and its errors quote nothing of the
    /// answer, which is full of names the owner may have no photo near.
    static func series(_ id: SeriesID, _ data: JSONValue, action: String)
        throws(ReadError) -> Series
    {
        guard case .object(let o) = data else {
            throw .unproven(action, "the answer is not an object")
        }
        guard case .string(let title)? = o["title"] else {
            throw .unproven(action, "the answer has no title in text")
        }
        guard case .array(let rows)? = o["items2"], !rows.isEmpty else {
            throw .unproven(action, "the answer has no list of items in 'items2'")
        }
        var items: [Series.Item] = []
        var names: [Int: String] = [:]
        for (n, row) in rows.enumerated() {
            guard case .object(let r) = row, let number = Parse.whole(r["id"]),
                  case .string(let name)? = r["name"]
            else {
                throw .unproven(action, "items2[\(n)] is not an item with an 'id' that is a "
                                + "number and a 'name' in text")
            }
            let text = replaced(name)
            if let had = names[number] {
                if had != text {
                    throw .unproven(action, "items2 has item \(number) twice, with two names")
                }
            } else {
                names[number] = text
                func words(_ key: String) -> String? {
                    guard case .string(let s)? = r[key] else { return nil }
                    let t = replaced(s).trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : t
                }
                items.append(.init(id: number, name: text, description: words("description"),
                                   link: words("link")))
            }
        }
        return Series(id: id, title: replaced(title), items: items,
                      ticked: try Parse.seriesTicks(action, data),
                      score: Parse.whole(o["score"]), max: Parse.whole(o["max"]), raw: o)
    }

    /// `manifest.text`: half a surrogate pair, which UTF-8 cannot hold, becomes U+FFFD.
    static func replaced(_ s: JSONString) -> String {
        switch s {
        case .text(let t): return t
        case .codePoints(let cps):
            var out = String.UnicodeScalarView()
            for cp in cps { out.append(Unicode.Scalar(cp) ?? "\u{FFFD}") }
            return String(out)
        }
    }

    /// The numbers as `share.collect` reads them: some arrive as text (`"54"`), a rank of
    /// -1 means unranked, and the three headline numbers and the size of the ATLAS list
    /// must be there.
    static func profile(_ data: JSONValue) throws(ReadError) -> ProfileNumbers {
        let action = "profile/get-profile-data"
        guard case .object(let profile) = data else {
            throw .malformed(action, "'data' is not an object")
        }
        var scores = JSONObject()
        if let s = profile["scores"], Py.truthy(s) {
            guard case .object(let o) = s else { throw .malformed(action, "'scores' is not an object") }
            scores = o
        }
        func score(_ key: String) -> Int? {
            guard let v = scores[key], v != .null, !Parse.isEmptyText(v),
                  let n = PyInt.int(v), n >= 0 else { return nil }
            return n
        }
        var required: [String: Int] = [:]
        for key in ["score_un", "score_atlas", "score_nm"] {
            guard let n = score(key) else { throw .api(action, "no \(key) in scores") }
            required[key] = n
        }
        // The size of the ATLAS list sits beside the scores. It is reviewed every year, so
        // a missing one is an error and not a number from memory.
        guard let total = Parse.whole(profile["atlas_count"]), total > 0 else {
            throw .api(action, "no atlas_count beside the scores")
        }
        return ProfileNumbers(
            un: required["score_un"]!, atlas: required["score_atlas"]!, atlasTotal: total,
            nm: required["score_nm"]!, rank: score("rank_nm"), countryRank: score("rank_country"),
            dare: score("score_mqp"), kye: score("score_kye"), tcc: score("score_tcc"),
            yes: score("score_yes"), slow11: score("score_slow11"), slow31: score("score_slow31"),
            slow101: score("score_slow101"), raw: profile)
    }
}
