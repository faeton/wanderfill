import WanderModel

// From answers to a plan: the end of `plan/review.py`. Everything here is pure; what it
// asks the server (the account, one series as `read_series` reads it, the snapshot) comes
// through `SeriesPlanReads`, which a live client answers and a test answers from a record.

/// What `plan_for_series` and `plan_for_named` ask the client, in the order they ask it.
public protocol SeriesPlanReads: Sendable {
    /// `client.account_id()`
    func accountID() async throws -> Int
    /// `read_series(client, series_id)`: the series' catalogue, and the ids ticked in it.
    func series(_ id: Int) async throws -> (info: SeriesInfo, ticked: Set<Int>)
    /// `client.snapshot([])`
    func snapshot() async throws -> JSONValue
}

/// Why no plan was made, as Python's exception type and its words.
public enum SeriesPlanError: Error, Equatable, CustomStringConvertible {
    case planInvalid(String)
    case accountMismatch(String)
    case drift(String)
    /// What Python raises where a snapshot is of another shape (a `KeyError`, ...).
    case python(PyError)

    public var type: String {
        switch self {
        case .planInvalid: return "PlanInvalid"
        case .accountMismatch: return "AccountMismatch"
        case .drift: return "DriftError"
        case .python(let e): return e.type
        }
    }

    public var message: String {
        switch self {
        case .planInvalid(let m), .accountMismatch(let m), .drift(let m): return m
        case .python(let e): return e.message
        }
    }

    public var description: String { "\(type): \(message)" }
}

public enum SeriesPlans {
    // -- what an op says --------------------------------------------------------------------

    /// `_km_text`
    static func kmText(_ km: Double) -> String {
        if km < 1 { return "\(Int((km * 1000).rounded(.toNearestOrEven))) m" }
        var s = Py.fixed(km, 2)
        while s.hasSuffix("0") { s.removeLast() }
        while s.hasSuffix(".") { s.removeLast() }
        return s + " km"
    }

    /// `_count`
    static func count(_ n: Int, _ one: String) -> String { "\(n) \(one)" + (n == 1 ? "" : "s") }

    /// `_photo_proof`: the facts of the page about one item, its flags with them, and
    /// nothing else.
    public static func photoProof(_ c: SeriesCandidate) -> JSONValue {
        let clock = c.at.description
        let at = String(clock.prefix(10)) + " " + String(clock.dropFirst(11).prefix(5))
        let detail = "nearest ground photo \(kmText(c.km)) away, \(at) by its own clock; "
            + "\(count(c.photos, "photo")) on \(count(c.days, "day")), from "
            + c.origins.joined(separator: ", ")
        var parts = [detail]
        if c.conflict { parts.append("conflict: a photo that day has an impossible jump") }
        if c.oneSpot { parts.append("one spot: every photo, on several days, has one coordinate") }
        if c.thin { parts.append("thin: one photo, or over 1 km away") }
        if c.fastNear != 0 { parts.append("\(count(c.fastNear, "fast photo")) near, not counted") }
        return .object(JSONObject([("kind", jsonString("ground_photo")),
                                   ("detail", jsonString(parts.joined(separator: "; ")))]))
    }

    /// `_tick`
    static func tick(_ series: Int, _ item: Int, _ name: String, method: String,
                     evidence: [String], proof: [JSONValue]) -> JSONValue {
        .object(JSONObject([
            ("kind", jsonString("tick_series")), ("bucket", jsonString("apply")), ("series", .int(series)),
            ("item", .int(item)), ("label", jsonString(Shown.shown(name, fallback: "item \(item)"))),
            ("confidence", .double(0.0)), ("method", jsonString(method)),
            ("evidence", .array(evidence.map(jsonString))), ("proof", .array(proof)),
        ]))
    }

    /// `_plan_of`: the plan, its basis the snapshot and the series' ticks as they were read,
    /// or `PlanInvalid` where it would not be valid. `created` is the plan's time, now.
    static func planOf(_ reads: some SeriesPlanReads, account: Int, seriesID: Int,
                       ticked: Set<Int>, ops: [JSONValue], sources: JSONValue,
                       params: JSONValue = .object(JSONObject()), created: String)
        async throws -> WirePlan
    {
        let snap = try await reads.snapshot()
        let fingerprint: String
        let takenAt: JSONValue
        do throws(PyError) {
            fingerprint = Basis.fingerprint(try Basis.of(snapshot: snap, regions: []))
            guard case .object(let o) = snap else {
                throw PyError("TypeError", "'\(Py.typeName(snap))' object is not subscriptable")
            }
            guard let t = o["taken_at"] else { throw PyError("KeyError", "'taken_at'") }
            takenAt = t
        } catch {
            throw SeriesPlanError.python(error)
        }
        let basis = JSONObject([
            ("fingerprint", jsonString(fingerprint)),
            ("series_ticked", .object(JSONObject([(String(seriesID),
                                                   .array(ticked.sorted().map(JSONValue.int)))]))),
            // gives a plan built again a journal of its own
            ("taken_at", takenAt),
        ])
        let fields = JSONObject([
            ("account", .int(account)), ("ops", .array(ops)), ("basis", .object(basis)),
            ("sources", sources), ("params", params), ("created", jsonString(created)),
        ])
        let plan = try WirePlan(fields: fields)
        let problems = Validate.problems(plan)
        if !problems.isEmpty {
            throw SeriesPlanError.planInvalid("the plan would not be valid: "
                                              + problems.joined(separator: "; "))
        }
        return plan
    }

    /// `yes_items`: what the owner said yes to in one series. `n`, `q` and no answer are
    /// not yes.
    public static func yesItems(_ list: SeriesList, _ answers: [SeriesObjectKey: String],
                                _ seriesID: Int) -> [SeriesCandidate] {
        list.candidates.filter {
            $0.series == seriesID && answers[SeriesObjectKey(series: $0.series, item: $0.item)] == "y"
        }
    }

    static func same(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }

    /// `plan_for_series`: the plan that ticks what the owner said yes to in one series of
    /// `list`. `said` is the owner's replies by item, quoted in the proof of the ticks they
    /// answered.
    ///
    /// The account and the series are read live. An item ticked by now is left out, and a
    /// plan may come back with no ops. A yes to an item that is gone, or whose id has
    /// another name than the one that was shown, refuses the whole plan as drift.
    public static func forSeries(
        _ list: SeriesList, answers: [SeriesObjectKey: String], seriesID: Int,
        reads: some SeriesPlanReads, answersSHA256: String? = nil,
        said: [SeriesObjectKey: [String]]? = nil, created: String = PythonClock.utcNowISO()
    ) async throws -> WirePlan {
        if SeriesCandidates.skipSeries.contains(seriesID)
            || list.candidates.allSatisfy({ $0.series != seriesID }) {
            throw SeriesPlanError.planInvalid("series \(seriesID) is not on this list")
        }
        let account = try await reads.accountID()
        if account != list.account {
            throw SeriesPlanError.accountMismatch(
                "the list was made for account \(list.account), logged in as \(account)")
        }
        let (info, ticked) = try await reads.series(seriesID)
        let yes = yesItems(list, answers, seriesID)
        for (what, bad) in [
            ("not in the series any more", yes.filter { info.items[$0.item] == nil }),
            ("under another name in the series now", yes.filter { c in
                !ticked.contains(c.item) && !(info.items[c.item].map { same($0, c.name) } ?? false)
            }),
        ] where !bad.isEmpty {
            let names = bad.map { "\(Shown.shown($0.name, fallback: "(no name)")) (\($0.item))" }
                .joined(separator: ", ")
            throw SeriesPlanError.drift("series \(seriesID): \(what): \(names). No plan was made; "
                                        + "run `series review` again.")
        }
        let listName = list.sha256.prefix(12)
        let ops = yes.filter { !ticked.contains($0.item) }.map { c in
            tick(c.series, c.item, c.name, method: "series review: ground photos, owner's answer",
                 evidence: ["The owner answered \"I was there\" on list \(listName)."],
                 proof: [photoProof(c)] + (said?[SeriesObjectKey(series: c.series, item: c.item)] ?? [])
                    .map { .object(JSONObject([("kind", jsonString("memory")),
                                               ("detail", jsonString("the owner's reply: \($0)"))])) })
        }
        var sources: [JSONValue] = [.object(JSONObject([("kind", jsonString("manifest")),
                                                        ("sha256", jsonString(list.sha256))]))]
        if let answersSHA256, !answersSHA256.isEmpty {
            sources.append(.object(JSONObject([("kind", jsonString("answers")),
                                               ("sha256", jsonString(answersSHA256))])))
        }
        sources.append(.object(JSONObject([("kind", jsonString("photos")),
                                           ("origins", list.params["origins"]!)])))
        return try await planOf(reads, account: account, seriesID: seriesID, ticked: ticked,
                                ops: ops, sources: .array(sources), params: .object(list.params),
                                created: created)
    }

    /// `plan_for_named`: the plan that ticks the one item of a series whose name is exactly
    /// `name`. `said` is the owner's own words, kept as they are. No ops when it is ticked
    /// already. A name that is not there, or is there twice, is refused with a text that
    /// has no name in it and nothing about how near it was: the nearest name is a proposal.
    public static func forNamed(
        seriesID: Int, name: JSONString, said: JSONString, reads: some SeriesPlanReads,
        created: String = PythonClock.utcNowISO()
    ) async throws -> WirePlan {
        if seriesID <= 0 { throw SeriesPlanError.planInvalid("\(seriesID) is not the id of a series") }
        let words = said.codePointArray
        if !words.contains(where: { Py.isPrintable($0) && !Py.isSpace($0) }) {
            throw SeriesPlanError.planInvalid(
                "what the owner said is empty, and it is the only evidence there is")
        }
        if Py.strip(name.codePointArray).isEmpty { throw SeriesPlanError.planInvalid("the name is empty") }
        guard case .text(let saidText) = said else {
            throw SeriesPlanError.planInvalid("what the owner said is not text that a file can keep")
        }
        let account = try await reads.accountID()
        let (info, ticked) = try await reads.series(seriesID)
        let items = info.items.filter { JSONString($0.value) == name }.map(\.key)
        if items.isEmpty {
            throw SeriesPlanError.planInvalid(
                "series \(seriesID) has no item with exactly that name, letter for letter. "
                + "Nothing near it is looked for")
        }
        if items.count > 1 {
            throw SeriesPlanError.planInvalid(
                "series \(seriesID) has more than one item with exactly that name, so the name "
                + "does not say which")
        }
        let label = Py.text(name)
        let ops = items.filter { !ticked.contains($0) }.map { item in
            tick(seriesID, item, label, method: "named by the owner",
                 evidence: ["The owner named this item themselves."],
                 proof: [.object(JSONObject([("kind", jsonString("memory")), ("detail", jsonString(saidText))]))])
        }
        return try await planOf(reads, account: account, seriesID: seriesID, ticked: ticked,
                                ops: ops, sources: .array([.object(JSONObject([("kind", jsonString("memory"))]))]),
                                created: created)
    }
}
