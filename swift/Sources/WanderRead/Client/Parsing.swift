import WanderModel

// How `api/client.py` reads what the server sends: which values are an id, a date, a
// visit; and which make a strict read refuse. Pure, and recorded as fixtures
// (`visit_row`, `strict_list`).

/// Python's `int(x)` on a JSON value.
enum PyInt {
    enum Failure: Error { case type, value, overflow }

    static func convert(_ v: JSONValue) -> Result<Int, Failure> {
        switch v {
        case .int(let n): return .success(n)
        case .bool(let b): return .success(b ? 1 : 0)
        case .bigInt: return .failure(.overflow)  // an int Python holds and `Int` cannot
        case .double(let d):
            if d.isNaN { return .failure(.value) }
            if d.isInfinite { return .failure(.overflow) }
            let t = d.rounded(.towardZero)
            guard t >= -9.2e18, t <= 9.2e18 else { return .failure(.overflow) }
            return .success(Int(t))
        case .string(let s):
            guard let text = s.string else { return .failure(.value) }
            return parse(text).map(Result.success) ?? .failure(.value)
        case .null, .array, .object: return .failure(.type)
        }
    }

    static func int(_ v: JSONValue) -> Int? { try? convert(v).get() }

    /// `int("  -1_000 ")`: white space around, a sign, ASCII digits with single
    /// underscores between them. (Python also takes digits of other scripts; the server
    /// sends none.)
    static func parse(_ text: String) -> Int? {
        let ws: Set<Unicode.Scalar> = [" ", "\t", "\n", "\r", "\u{0B}", "\u{0C}"]
        var s = Array(text.unicodeScalars)
        while let f = s.first, ws.contains(f) { s.removeFirst() }
        while let l = s.last, ws.contains(l) { s.removeLast() }
        var negative = false
        if let f = s.first, f == "+" || f == "-" {
            negative = f == "-"
            s.removeFirst()
        }
        guard !s.isEmpty else { return nil }
        var n = 0
        var wasDigit = false
        for c in s {
            if c == "_" {
                guard wasDigit else { return nil }
                wasDigit = false
                continue
            }
            guard ("0"..."9").contains(c) else { return nil }
            let (m, o1) = n.multipliedReportingOverflow(by: 10)
            let (a, o2) = m.addingReportingOverflow(Int(c.value - 48))
            if o1 || o2 { return nil }
            n = a
            wasDigit = true
        }
        return wasDigit ? (negative ? -n : n) : nil
    }
}

enum Parse {
    /// `_whole`: an int that is not a bool, or the digits of one; nothing else.
    static func whole(_ v: JSONValue?) -> Int? {
        switch v {
        case .int(let n): return n
        case .string(let s):
            guard let text = s.string else { return nil }
            let u = Array(text.utf8)
            guard !u.isEmpty, u.count <= 10, u.allSatisfy({ (0x30...0x39).contains($0) })
            else { return nil }
            return Int(text)
        default: return nil
        }
    }

    static func isEmptyText(_ v: JSONValue?) -> Bool {
        if case .string(let s) = v { return s.codePointArray.isEmpty }
        return false
    }

    /// `str(v)[:n]`, then `repr` of that: how a strict read quotes what it refuses.
    static func quoted(_ v: JSONValue, _ n: Int) -> String {
        let text = Array(Py.str(v).unicodeScalars.prefix(n))
        return Py.repr(JSONString(String(String.UnicodeScalarView(text))))
    }

    static func prefix(_ text: String, _ n: Int) -> String {
        String(String.UnicodeScalarView(Array(text.unicodeScalars.prefix(n))))
    }

    // -- one end of a visit -------------------------------------------------------------

    /// `_date_parts`: `year_from`/`month_from`/`day_from` as a day, a year, or no date.
    ///
    /// Four shapes come back and all four are real: fully dated, year only, nothing at
    /// all, and a year of 0 with no month or day, which is nothing at all too. Reading
    /// the year-only shape as no date is the expensive mistake: the next write would
    /// erase a year the owner recorded.
    ///
    /// `nil` is Python's `OverflowError`, for a part that is infinite or past any `Int`:
    /// the row cannot be read.
    static func dateParts(_ raw: JSONObject, _ side: String) -> VisitEnd? {
        let parts = ["year", "month", "day"].map { raw["\($0)_\(side)"] ?? .null }
        if parts[0] == .null || isEmptyText(parts[0]) { return .absent }
        func int(_ v: JSONValue) -> Result<Int, PyInt.Failure> { PyInt.convert(v) }
        if parts[1...].contains(where: { $0 == .null || isEmptyText($0) }) {
            switch int(parts[0]) {
            case .success(let year): return (1900...2100).contains(year) ? .year(year) : .absent
            case .failure(.overflow): return nil
            case .failure: return .absent
            }
        }
        var ymd: [Int] = []
        for p in parts {
            switch int(p) {
            case .success(let n): ymd.append(n)
            case .failure(.overflow): return nil
            case .failure: return .absent
            }
        }
        guard (1...9999).contains(ymd[0]), (1...12).contains(ymd[1]), ymd[2] >= 1,
              ymd[2] <= Day.monthLength(ymd[0], ymd[1])
        else { return .absent }
        return .day(Day(ymd[0], ymd[1], ymd[2]))
    }

    // -- one visit row ------------------------------------------------------------------

    /// `Visit.from_api`: one row, read leniently, for display. No quality is 3 and no
    /// dates is an undated visit. A row read this way is never the basis of a write: see
    /// `rowProblem`.
    static func visit(_ row: JSONValue, region: Int, action: String) throws(ReadError) -> Visit {
        guard case .object(let raw) = row else {
            throw .malformed(action, "a visit of region \(region) is not an object")
        }
        guard let idValue = raw["id"], let id = PyInt.int(idValue) else {
            throw .malformed(action, "a visit of region \(region) has no id that is a number")
        }
        guard let from = dateParts(raw, "from"), let to = dateParts(raw, "to") else {
            throw .malformed(action, "visit \(id) of region \(region) has a date that is no number")
        }
        guard let quality = PyInt.int(raw["quality"] ?? .int(3)) else {
            throw .malformed(action, "visit \(id) of region \(region) has a quality that is "
                             + "no number")
        }
        var trip: TripID?
        if let t = raw["trip_id"], Py.truthy(t) {
            guard let n = PyInt.int(t) else {
                throw .malformed(action, "visit \(id) of region \(region) has a trip_id that is "
                                 + "no number")
            }
            trip = TripID(raw: n)
        }
        return Visit(id: VisitID(raw: id), region: RegionID(raw: region), from: from, to: to,
                     quality: StoredQuality(raw: quality), trip: trip)
    }

    static let visitDates = ["year_from", "month_from", "day_from", "year_to", "month_to", "day_to"]

    /// `_row_problem`: why one visit row cannot be read as proof, or `nil`.
    static func rowProblem(_ row: JSONValue) -> String? {
        guard case .object(let raw) = row else { return "it is not an object" }
        let needed = ["id", "quality", "trip_id"] + visitDates
        let absent = needed.filter { raw[$0] == nil }
        if !absent.isEmpty { return "it has no \(absent.joined(separator: ", "))" }
        for f in ["id", "quality"] where whole(raw[f]) == nil {
            return "its \(f) is \(quoted(raw[f]!, 30))"
        }
        for f in ["trip_id"] + visitDates where raw[f]! != .null && whole(raw[f]) == nil {
            return "its \(f) is \(quoted(raw[f]!, 30))"
        }
        for side in ["from", "to"] {
            let parts = ["year", "month", "day"].map { raw["\($0)_\(side)"]! }
            // An end of nothing but nulls and zeroes is no date. A zero beside a real part
            // is refused, not made vaguer.
            let given = Set(parts.compactMap { whole($0) })
            let real = given.subtracting([0])
            if !real.isEmpty, given.contains(0) || dateParts(raw, side) == .absent
                || dateParts(raw, side) == nil
            {
                return "its \(side) date is \(Py.repr(.array(parts)))"
            }
        }
        return nil
    }

    // -- lists read as proof ------------------------------------------------------------

    /// `strict_ids`: the ids of a list read as proof. Anything that is not one raises
    /// instead of being dropped, because an id that is skipped reads as "not ticked".
    static func strictIDs(_ action: String, _ values: JSONValue) throws(ReadError) -> Set<Int> {
        guard case .array(let items) = values else {
            throw .unproven(action, "\(quoted(values, 60)) is not a list of ids")
        }
        var out = Set<Int>()
        for v in items {
            guard let n = whole(v) else {
                throw .unproven(action, "the list holds \(quoted(v, 60)), which is not an id")
            }
            out.insert(n)
        }
        return out
    }

    /// `series_ticks`: the ticked ids in one series' answer. The error quotes nothing of
    /// the answer, which is full of names the owner may have no photo near.
    static func seriesTicks(_ action: String, _ data: JSONValue) throws(ReadError) -> Set<Int> {
        guard case .object(let o) = data, case .array(let ids)? = o["visited"] else {
            throw .unproven(action, "the answer has no 'visited' list of what is ticked")
        }
        var out = Set<Int>()
        for (i, v) in ids.enumerated() {
            guard let n = whole(v) else { throw .unproven(action, "visited[\(i)] is not an id") }
            out.insert(n)
        }
        return out
    }

    /// `series_items`: the ids of everything in one series.
    static func seriesItems(_ action: String, _ data: JSONValue) throws(ReadError) -> Set<Int> {
        guard case .object(let o) = data, case .array(let rows)? = o["items2"] else {
            throw .unproven(action, "the answer has no 'items2' list of what is in it")
        }
        var out = Set<Int>()
        for (i, row) in rows.enumerated() {
            guard case .object(let r) = row, let n = whole(r["id"]) else {
                throw .unproven(action, "items2[\(i)] has no id that is a number")
            }
            out.insert(n)
        }
        return out
    }

    /// `series_tick_counts`: how many objects are ticked in each series, by series id. A
    /// count is not the ticks, and is never what a plan rests on. Strict, in Python's
    /// words, and quoting no row.
    static func seriesTickCounts(_ action: String, _ data: JSONValue) throws(ReadError) -> [Int: Int] {
        guard case .object(let o) = data, case .array(let rows)? = o["data"], !rows.isEmpty else {
            throw .unproven(action, "the answer has no non-empty 'data' list of series")
        }
        var out: [Int: Int] = [:]
        for (i, row) in rows.enumerated() {
            var id: JSONValue?, score: JSONValue?
            if case .object(let r) = row { (id, score) = (r["id"], r["score"]) }
            // `type(x) is int`: a whole number as JSON writes one, not its digits in text
            // and not `true`.
            guard case .int(let sid)? = id else {
                throw .unproven(action, "data[\(i)] has no id that is a number")
            }
            guard case .int(let n)? = score, n >= 0 else {
                throw .unproven(action, "data[\(i)] has no score that is a count")
            }
            if let had = out[sid] {
                if had != n { throw .unproven(action, "data[\(i)] repeats a series with another score") }
            } else {
                out[sid] = n
            }
        }
        return out
    }

    /// `_list_in`: the list a strict read needs, or the error that says it is not there.
    static func list(in data: JSONValue, _ field: String, _ action: String,
                     redact: (String) -> String = { $0 }) throws(ReadError) -> [JSONValue]
    {
        if case .object(let o) = data, case .array(let items)? = o[field] { return items }
        throw .unproven(action, "the answer has no \(Py.repr(JSONString(field))) list to check "
                        + "against: \(redact(prefix(Py.str(data), 200)))")
    }
}

extension Day {
    /// The days of a month, for `datetime.date(y, m, d)`'s own check.
    static func monthLength(_ year: Int, _ month: Int) -> Int {
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
    }
}
