/// The executable model (docs/swift-rebuild.md, section 5): what `apply` and `check` may run.
///
/// The only way to one is `ExecutablePlan.make`, and it starts with `validate`: a plan with
/// a single problem gives problems, not a plan. What it holds cannot hold a wrong value:
///
/// - ids of different namespaces are different types, so region 570 and quadrant 570 cannot
///   reach the same function (AGENTS.md section 7's table, as types);
/// - a planned quality is 1 to 6, and there is no case 0 to send by mistake;
/// - dates have one type per context (section 5.3);
/// - there is no delete case (R7; `EthosTests`).
///
/// Each op keeps the wire op it came from: its key, the journal's and the duplicate check's,
/// is taken from the wire op as Python takes it, and a trip's members are sent as they were
/// spelled, which is what that key covers.

// -- ids ----------------------------------------------------------------------------------

/// One id type per namespace. No initialiser takes another id type.
public protocol WireID: Hashable, Sendable, CustomStringConvertible {
    var raw: Int { get }
    init(raw: Int)
}

extension WireID {
    public var description: String { String(raw) }
    public var json: JSONValue { .int(raw) }
}

public struct RegionID: WireID { public let raw: Int; public init(raw: Int) { self.raw = raw } }
public struct DareID: WireID { public let raw: Int; public init(raw: Int) { self.raw = raw } }
public struct QuadrantID: WireID { public let raw: Int; public init(raw: Int) { self.raw = raw } }
public struct TCCID: WireID { public let raw: Int; public init(raw: Int) { self.raw = raw } }
public struct SeriesID: WireID { public let raw: Int; public init(raw: Int) { self.raw = raw } }
public struct TripID: WireID { public let raw: Int; public init(raw: Int) { self.raw = raw } }
public struct VisitID: WireID { public let raw: Int; public init(raw: Int) { self.raw = raw } }
public struct AccountID: WireID { public let raw: Int; public init(raw: Int) { self.raw = raw } }

public struct SeriesItem: Hashable, Sendable {
    public let series: SeriesID
    public let item: Int

    public init(series: SeriesID, item: Int) {
        self.series = series
        self.item = item
    }
}

// -- quality ------------------------------------------------------------------------------

/// A quality as the server stores it, 0 to 6, where 0 is "no visit". Read, never planned.
public struct StoredQuality: Hashable, Sendable {
    public let raw: Int
    public init(raw: Int) { self.raw = raw }

    /// A transit (1) is stored and does not mark the region; nor does 0, "no visit".
    public var marksRegion: Bool { raw >= 2 }
}

/// What a plan may send: 1 to 6 only.
public enum PlannedQuality: Int, CaseIterable, Sendable {
    case transit = 1, minimal, good, worked, lived, travelguru

    /// A transit is stored and does not mark the region (`MARKS_REGION_FROM = 2`).
    public var marksRegion: Bool { rawValue >= 2 }

    /// `QUALITY` in `api/client.py`.
    public var siteWords: String {
        switch self {
        case .transit: return "transit"
        case .minimal: return "minimal visit"
        case .good: return "good visit"
        case .worked: return "worked here"
        case .lived: return "lived here"
        case .travelguru: return "travelguru"
        }
    }
}

// -- dates --------------------------------------------------------------------------------

/// One end of a standalone visit: each end on its own is absent, a year or a day.
public enum VisitEnd: Hashable, Sendable {
    case absent
    case year(Int)
    case day(Day)
}

public struct VisitDates: Hashable, Sendable {
    public let from: VisitEnd
    public let to: VisitEnd
}

/// A trip's own dates: two full days.
public struct TripHeader: Hashable, Sendable {
    public let from: Day
    public let to: Day
}

/// A trip member's dates: none, two full days, or two bare years.
public enum MemberDates: Hashable, Sendable {
    case none
    case days(Day, Day)
    case years(Int, Int)
}

public struct TripMember: Hashable, Sendable {
    public let region: RegionID
    public let quality: PlannedQuality
    public let hidden: Bool
    public let dates: MemberDates
    /// The row as the plan spells it, which is what is sent and what the key covers.
    public let wire: JSONObject
}

// -- ops ----------------------------------------------------------------------------------

public enum ExecutableOp: Hashable, Sendable {
    case addVisit(RegionID, PlannedQuality, VisitDates)
    case updateVisit(RegionID, VisitID, PlannedQuality, VisitDates, allowVaguer: Bool)
    case createTrip(TripHeader, [TripMember])
    case markDare(DareID)
    case markKye(QuadrantID)
    case markTCC(TCCID)
    case tickSeries(SeriesItem)

    /// `regions_touched` for one op: the region ids it can change. Exhaustive, so a new
    /// kind has to say which namespace its id is in. KYE, TCC and series ids are not
    /// regions, whatever their numbers.
    public var regionsTouched: [RegionID] {
        switch self {
        case .addVisit(let r, _, _), .updateVisit(let r, _, _, _, _): return [r]
        case .createTrip(_, let members): return members.map(\.region)
        case .markDare, .markKye, .markTCC, .tickSeries: return []
        }
    }
}

public struct ExecutableEntry: Sendable {
    /// Its index among all the plan's ops, as `validate` and the journal name it.
    public let index: Int
    public let wire: WireOp
    public let op: ExecutableOp
    /// `Op.key`, from the wire op.
    public let key: String
}

public struct ExecutablePlan: Sendable {
    public let account: AccountID
    public let wire: WirePlan
    /// The apply bucket, in file order. Ops left in review or reject are never run.
    public let entries: [ExecutableEntry]

    public var regionsTouched: [RegionID] {
        Array(Set(entries.flatMap(\.op.regionsTouched))).sorted { $0.raw < $1.raw }
    }

    /// The plan, or every problem `validate` finds, in its words. A plan Python would
    /// accept and Swift cannot hold (an id past `Int`) is refused with its own message:
    /// that is the one place this is stricter than Python.
    public static func make(_ plan: WirePlan) -> Result<ExecutablePlan, Problems> {
        let problems = Validate.problems(plan)
        if !problems.isEmpty { return .failure(Problems(messages: problems)) }
        var entries: [ExecutableEntry] = []
        var unfit: [String] = []
        guard case .int(let account) = plan.account else {
            return .failure(Problems(messages: ["plan account \(Py.r(plan.account)) is past what "
                                                + "this version can hold"]))
        }
        for (i, wire) in plan.ops.enumerated() where Py.eq(wire.bucket, Validate.s("apply")) {
            do {
                let op = try build(wire)
                entries.append(ExecutableEntry(index: i, wire: wire, op: op,
                                               key: try OpKeys.key(wire)))
            } catch {
                unfit.append("ops[\(i)] \(Py.str(wire.kind)) \(Py.r(wire.label)): \(error.message)")
            }
        }
        if !unfit.isEmpty { return .failure(Problems(messages: unfit)) }
        return .success(ExecutablePlan(account: AccountID(raw: account), wire: plan,
                                       entries: entries))
    }

    public struct Problems: Error, Equatable {
        public let messages: [String]
    }

    // -- from a valid wire op ------------------------------------------------------------

    static func int(_ v: JSONValue, _ name: String) throws(PyError) -> Int {
        switch v {
        case .int(let n): return n
        case .bigInt(let s):
            throw PyError("Unfit", "\(name) \(s) is past what this version can hold")
        default:
            throw PyError("Unfit", "\(name) is not an integer")  // validate says it is
        }
    }

    static func quality(_ v: JSONValue) throws(PyError) -> PlannedQuality {
        guard case .int(let q) = v, let pq = PlannedQuality(rawValue: q) else {
            throw PyError("Unfit", "quality \(Py.r(v)) is not 1 to 6")
        }
        return pq
    }

    static func visitEnd(_ v: JSONValue) -> VisitEnd {
        switch Validate.parseWhen(v) {
        case .success(.date(let d)?): return .day(d)
        case .success(.year(let y)?): return .year(y)
        default: return .absent  // None; validate has refused anything else
        }
    }

    static func day(_ v: JSONValue) throws(PyError) -> Day {
        guard case .success(.date(let d)?) = Validate.parseWhen(v) else {
            throw PyError("Unfit", "\(Py.r(v)) is not a day")
        }
        return d
    }

    static func build(_ w: WireOp) throws(PyError) -> ExecutableOp {
        let kind = Py.str(w.kind)
        let dates = VisitDates(from: visitEnd(w.dateFrom), to: visitEnd(w.dateTo))
        switch kind {
        case "add_visit":
            return .addVisit(RegionID(raw: try int(w.region, "region")), try quality(w.quality),
                             dates)
        case "update_visit":
            guard case .bool(let vaguer) = w.allowVaguer else {
                throw PyError("Unfit", "allow_vaguer is not true or false")
            }
            return .updateVisit(RegionID(raw: try int(w.region, "region")),
                                VisitID(raw: try int(w.visitID, "visit_id")),
                                try quality(w.quality), dates, allowVaguer: vaguer)
        case "create_trip":
            let header = TripHeader(from: try day(w.dateFrom), to: try day(w.dateTo))
            guard case .array(let rows) = w.regions else {
                throw PyError("Unfit", "regions is not a list")
            }
            var members: [TripMember] = []
            for row in rows {
                guard case .object(let r) = row else { throw PyError("Unfit", "a region is not an object") }
                let from = Validate.sideOf(r, "from").0, to = Validate.sideOf(r, "to").0
                let memberDates: MemberDates
                switch (from, to) {
                case let (.date(a)?, .date(b)?): memberDates = .days(a, b)
                case let (.year(a)?, .year(b)?): memberDates = .years(a, b)
                default: memberDates = .none  // validate allows both ends or neither
                }
                let hidden = r["hidden"].map { Py.eq($0, .int(1)) || Py.eq($0, Validate.s("1")) }
                members.append(TripMember(region: RegionID(raw: try int(r["id"] ?? .null, "id")),
                                          quality: try quality(r["quality"] ?? .null),
                                          hidden: hidden ?? false, dates: memberDates, wire: r))
            }
            return .createTrip(header, members)
        case "mark_dare": return .markDare(DareID(raw: try int(w.region, "region")))
        case "mark_kye": return .markKye(QuadrantID(raw: try int(w.item, "item")))
        case "mark_tcc": return .markTCC(TCCID(raw: try int(w.item, "item")))
        case "tick_series":
            return .tickSeries(SeriesItem(series: SeriesID(raw: try int(w.series, "series")),
                                          item: try int(w.item, "item")))
        default:
            throw PyError("Unfit", "unknown kind")  // validate refuses it first
        }
    }
}

extension WirePlan {
    /// `regions_touched(ops)` on wire ops, as Python runs it on any op it is given.
    public static func regionsTouched(_ ops: [WireOp]) throws(PyError) -> [JSONValue] {
        var out: [JSONValue] = []
        func add(_ v: JSONValue) throws(PyError) {
            let n = try pyInt(v)
            if !out.contains(where: { Py.eq($0, n) }) { out.append(n) }
        }
        for op in ops {
            if Validate.isIn(op.kind, ["add_visit", "update_visit"]), op.region != .null {
                try add(op.region)
            } else if Py.eq(op.kind, Validate.s("create_trip")) {
                for r in try Py.iterate(op.regions) {
                    let id = try Py.get(r, "id")
                    if id != .null { try add(id) }
                }
            }
        }
        return try Py.sorted(out)
    }

    /// `int(v)` for the values a plan holds.
    static func pyInt(_ v: JSONValue) throws(PyError) -> JSONValue {
        switch v {
        case .int, .bigInt: return v
        case .bool(let b): return .int(b ? 1 : 0)
        case .double(let d):
            guard d.isFinite else {
                throw PyError(d.isNaN ? "ValueError" : "OverflowError",
                              d.isNaN ? "cannot convert float NaN to integer"
                                      : "cannot convert float infinity to integer")
            }
            return .int(Int(d.rounded(.towardZero)))
        case .string(let s):
            let t = Py.text(s).split(whereSeparator: { " \t\n\r\u{0B}\u{0C}".contains($0) })
            if t.count == 1, let n = Int(t[0]) { return .int(n) }
            throw PyError("ValueError", "invalid literal for int() with base 10: \(Py.repr(s))")
        default:
            throw PyError("TypeError", "int() argument must be a string, a bytes-like object or "
                          + "a real number, not '\(Py.typeName(v))'")
        }
    }
}
