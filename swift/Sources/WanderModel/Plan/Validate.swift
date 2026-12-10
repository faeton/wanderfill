/// `validate(plan)` from `plan/model.py`: everything wrong with a plan that can be known
/// without the server, in Python's words, in Python's order.
///
/// Ported line for line, because its messages are what a person reads before approving a
/// plan, and because a plan that validates in one language and not the other would apply in
/// one and be refused by the other. Pure: no network, no clock.
public enum Validate {
    static let kinds = ["add_visit", "update_visit", "create_trip", "mark_dare", "mark_kye",
                        "mark_tcc", "tick_series"]
    static let buckets = ["apply", "review", "reject"]
    static let proofKinds = ["document", "fast_photo", "ground_photo", "memory"]  // sorted
    static let intFields = ["region", "visit_id", "series", "item", "quality"]

    static func s(_ v: String) -> JSONValue { .string(JSONString(v)) }

    static func isIn(_ v: JSONValue, _ options: [String]) -> Bool {
        options.contains { Py.eq(v, s($0)) }
    }

    // -- dates ----------------------------------------------------------------------------

    struct Msg: Error, Equatable {
        let text: String
        init(_ text: String) { self.text = text }
    }

    package enum When: Equatable {
        case date(Day)
        case year(Int)
    }

    /// `parse_when`: nil for None, or the `ValueError` message.
    package static func parseWhen(_ v: JSONValue) -> Result<When?, PyError> {
        if case .null = v { return .success(nil) }
        guard case .string(let text) = v else {
            return .failure(PyError("ValueError", "\(Py.r(v)) is not text"))
        }
        let cps = text.codePointArray
        if cps.count == 4, Py.digitsOnly(text) {
            let year = Int(Py.text(text))!
            guard (1900...2100).contains(year) else {
                return .failure(PyError("ValueError", "implausible year: \(year)"))
            }
            return .success(.year(year))
        }
        if cps.count == 10 {
            do {
                let day = try Day.fromisoformat(text)
                if JSONString(day.description) == text { return .success(.date(day)) }
            } catch {
                return .failure(error)
            }
        }
        return .failure(PyError("ValueError", "\(Py.r(v)) is not YYYY-MM-DD or a bare YYYY"))
    }

    /// `_when_of`: a date, a year, nil, or the message.
    static func whenOf(_ v: JSONValue, full: Bool = false) -> Result<When?, Msg> {
        switch parseWhen(v) {
        case .failure(let e):
            return .failure(Msg("\(Py.r(v)) cannot be used as a date (\(e.message))"))
        case .success(nil):
            return .success(nil)
        case .success(.year(let y)?):
            return full ? .failure(Msg("\(Py.r(v)) is not YYYY-MM-DD")) : .success(.year(y))
        case .success(let w):
            return .success(w)
        }
    }

    /// `_backwards`: start after end, by day where both are days, by year otherwise.
    static func backwards(_ a: When, _ b: When) -> Bool {
        switch (a, b) {
        case let (.date(x), .date(y)): return x > y
        case let (.year(x), .year(y)): return x > y
        default:
            func year(_ w: When) -> Int {
                switch w {
                case .date(let d): return d.year
                case .year(let y): return y
                }
            }
            return year(a) > year(b)
        }
    }

    static func spanProblem(_ start: JSONValue, _ end: JSONValue) -> String? {
        let pair = [whenOf(start), whenOf(end)]
        var got: [When?] = []
        for w in pair {
            switch w {
            case .failure(let m): return m.text
            case .success(let v): got.append(v)
            }
        }
        if let a = got[0], let b = got[1], backwards(a, b) {
            return "starts \(Py.str(start)) after it ends \(Py.str(end))"
        }
        return nil
    }

    // -- a trip region's own dates --------------------------------------------------------

    /// `int(v)` passed to a C `int` parameter of `datetime.date`: the `OverflowError`.
    static func cInt(_ v: JSONValue) throws(PyError) -> Int {
        switch v {
        case .int(let n):
            if n > Int(Int32.max) {
                throw PyError("OverflowError", "signed integer is greater than maximum")
            }
            if n < Int(Int32.min) {
                throw PyError("OverflowError", "signed integer is less than minimum")
            }
            return n
        case .bigInt:
            throw PyError("OverflowError", "Python int too large to convert to C long")
        default:
            fatalError("cInt of a non-int")
        }
    }

    /// `_side_of`: one end of a trip region's dates, or why it cannot be one.
    static func sideOf(_ region: JSONObject, _ which: String) -> (When?, String?) {
        let parts = ["year", "month", "day"]
        var given: [(String, JSONValue)] = []
        for p in parts {
            let v = region["\(p)_\(which)"] ?? .null
            if case .null = v { continue }
            if case .string(let t) = v, t.codePointArray.isEmpty { continue }
            given.append((p, v))
        }
        if given.isEmpty { return (nil, nil) }
        let names = given.map { "\($0.0)_\(which)" }.joined(separator: ", ")
        let has = Set(given.map(\.0))
        if !has.contains("year") { return (nil, "has \(names) but no year_\(which)") }
        if has.contains("month") != has.contains("day") {
            return (nil, "month_\(which) and day_\(which) come together, not one without the other")
        }
        var nums: [(String, JSONValue)] = []
        for (p, v) in given {
            guard let n = OpKeys.number(v) else { return (nil, "\(names) must be whole numbers") }
            nums.append((p, n))
        }
        let shown = nums.map { "\($0.0)=\(Py.r($0.1))" }.joined(separator: ", ")
        let year = nums[0].1
        // YearOnly(year): 1900...2100, as execution and the read-back enforce.
        let yearOK: Bool
        if case .int(let y) = year { yearOK = (1900...2100).contains(y) } else { yearOK = false }
        guard yearOK, case .int(let y) = year else {
            return (nil, "\(shown) is not usable (implausible year: \(Py.repr(year)))")
        }
        if nums.count == 1 { return (.year(y), nil) }
        do {
            let m = try cInt(nums[1].1), d = try cInt(nums[2].1)
            return (.date(try Day.checked(y, m, d)), nil)
        } catch {
            return (nil, "\(shown) is not usable (\(error.message))")
        }
    }

    static func tripProblems(_ op: WireOp) -> [String] {
        var out: [String] = []
        for (name, v) in [("date_from", op.dateFrom), ("date_to", op.dateTo)] {
            switch whenOf(v, full: true) {
            case .success(nil): out.append("\(name) is required (YYYY-MM-DD)")
            case .failure(let m): out.append("\(name): \(m.text)")
            default: break
            }
        }
        if out.isEmpty, case .success(let a?) = whenOf(op.dateFrom),
           case .success(let b?) = whenOf(op.dateTo), backwards(a, b) {
            out.append("starts \(Py.str(op.dateFrom)) after it ends \(Py.str(op.dateTo))")
        }
        guard case .array(let regions) = op.regions, !regions.isEmpty else {
            return out + ["needs a non-empty list of regions, not \(Py.r(op.regions))"]
        }
        var seen: [JSONValue] = []
        for (n, item) in regions.enumerated() {
            let at = "regions[\(n)]"
            guard case .object(let r) = item else {
                out.append("\(at) is not an object")
                continue
            }
            let id = r["id"] ?? .null
            if !Py.isInt(id) {
                out.append("\(at) has no integer id")
            } else if seen.contains(where: { Py.eq($0, id) }) {
                out.append("\(at): region \(Py.r(id)) is listed twice")
            } else {
                seen.append(id)
            }
            for e in r.entries where !OpKeys.tripRegionFields.contains(Py.text(e.key))
                || !(e.key.string != nil) {
                out.append("\(at) has a field \(Py.r(.string(e.key))); a trip region may carry "
                           + "only \(OpKeys.tripRegionFields.joined(separator: ", "))")
            }
            let h = r["hidden"] ?? .null
            let hiddenOK: Bool
            switch h {
            case .null: hiddenOK = true
            case .string: hiddenOK = isIn(h, ["0", "1"])
            case .int(let v): hiddenOK = v == 0 || v == 1
            default: hiddenOK = false
            }
            if !hiddenOK { out.append("\(at): hidden must be 0, 1 or absent, not \(Py.r(h))") }
            let q = r["quality"] ?? .null
            var qOK = false
            if case .int(let v) = q { qOK = (1...6).contains(v) }
            if !qOK { out.append("\(at) needs a quality from 1 to 6, not \(Py.r(q))") }
            let from = sideOf(r, "from"), to = sideOf(r, "to")
            let bad = [from.1, to.1].compactMap { $0 }.map { "\(at): \($0)" }
            out += bad
            if bad.isEmpty {
                let a = from.0, b = to.0
                if (a == nil) != (b == nil) {
                    out.append("\(at) has only its \(a != nil ? "from" : "to") date; a region "
                               + "gives both ends or neither")
                } else if let a, let b {
                    switch (a, b) {
                    case (.date, .year), (.year, .date):
                        out.append("\(at) has a full date at one end and a bare year at the other")
                    default:
                        if backwards(a, b) { out.append("\(at) starts after it ends") }
                    }
                }
            }
        }
        return out
    }

    static func proofProblems(_ proof: JSONValue) -> [String] {
        guard case .array(let items) = proof else {
            return ["proof must be a list of objects, not \(Py.r(proof))"]
        }
        var out: [String] = []
        for (n, p) in items.enumerated() {
            var kind: JSONValue = .null, detail: JSONValue = .null
            if case .object(let o) = p {
                kind = o["kind"] ?? .null
                detail = o["detail"] ?? .null
            }
            guard case .string = kind, isIn(kind, proofKinds) else {
                out.append("proof[\(n)] must be an object whose kind is one of "
                           + "\(proofKinds.joined(separator: ", ")), not \(Py.r(p))")
                continue
            }
            if case .string = detail { continue }
            out.append("proof[\(n)] needs a detail in text, not \(Py.r(detail))")
        }
        return out
    }

    /// `_op_problems`: one apply-bucket op on its own.
    static func opProblems(_ op: WireOp) -> [String] {
        var out: [String] = []
        for name in intFields {
            let v = op[name]
            if case .null = v { continue }
            if !Py.isInt(v) { out.append("\(name) must be an integer or absent, not \(Py.r(v))") }
        }
        if case .bool = op.allowVaguer {} else {
            out.append("allow_vaguer must be true or false, not \(Py.r(op.allowVaguer))")
        }
        var regionsOK = false
        if case .array(let rs) = op.regions {
            regionsOK = rs.allSatisfy { if case .object = $0 { return true } else { return false } }
        }
        if !regionsOK { out.append("regions must be a list of objects, not \(Py.r(op.regions))") }
        out += proofProblems(op.proof)
        if !out.isEmpty { return out }

        if Py.eq(op.kind, s("create_trip")) { return tripProblems(op) }
        if let why = spanProblem(op.dateFrom, op.dateTo) { out.append("dates: \(why)") }
        func need(_ name: String) {
            if case .null = op[name] { out.append("needs an integer \(name)") }
        }
        if isIn(op.kind, ["add_visit", "update_visit", "mark_dare"]) { need("region") }
        if isIn(op.kind, ["update_visit"]) { need("visit_id") }
        if isIn(op.kind, ["mark_kye", "mark_tcc", "tick_series"]) { need("item") }
        if isIn(op.kind, ["tick_series"]) { need("series") }
        if isIn(op.kind, ["add_visit", "update_visit"]) {
            var ok = false
            if case .int(let q) = op.quality { ok = (1...6).contains(q) }
            if !ok { out.append("needs a quality from 1 to 6, not \(Py.r(op.quality))") }
        }
        return out
    }

    /// `validate(plan)`: empty means valid.
    public static func problems(_ plan: WirePlan) -> [String] {
        var out: [String] = []
        if case .object = plan.basis {} else {
            out.append("plan basis must be an object, not \(Py.r(plan.basis))")
        }
        var schemaOK = false
        if case .int(let n) = plan.schema { schemaOK = n == WirePlan.schema }
        if !schemaOK {
            out.append("plan schema is \(Py.r(plan.schema)); this version reads schema "
                       + "\(WirePlan.schema) only")
        }
        if !Py.isInt(plan.account) {
            out.append("plan account must be an integer, not \(Py.r(plan.account))")
        }

        var seenKey: [String: Int] = [:]
        var adds: [(JSONValue, Int)] = []
        var updated: [(JSONValue, Int)] = []
        for (i, op) in plan.ops.enumerated() {
            let who = "ops[\(i)] \(Py.str(op.kind)) \(Py.r(op.label))"
            if !isIn(op.kind, kinds) {
                out.append("\(who): unknown kind")
                continue
            }
            if !isIn(op.bucket, buckets) {
                out.append("\(who): unknown bucket \(Py.r(op.bucket))")
                continue
            }
            if !Py.eq(op.bucket, s("apply")) { continue }
            let own = opProblems(op)
            if !own.isEmpty {
                out += own.map { "\(who): \($0)" }
                continue
            }
            let key: String
            do {
                key = try OpKeys.key(op)
            } catch {
                out.append("\(who): its regions cannot be keyed (\(error.message))")
                continue
            }
            if let first = seenKey[key] {
                out.append("\(who): the same write twice: it has the same key \(key) as "
                           + "ops[\(first)]. Remove one and re-plan.")
                continue
            }
            seenKey[key] = i
            if Py.eq(op.kind, s("add_visit")) {
                let same: JSONValue = .array([op.region, op.dateFrom, op.dateTo])
                if let earlier = adds.first(where: { Py.eq($0.0, same) }) {
                    out.append("\(who): adds region \(Py.str(op.region)) for "
                               + "\(Py.str(op.dateFrom))..\(Py.str(op.dateTo)) a second time "
                               + "(ops[\(earlier.1)]), which would duplicate the visit")
                } else {
                    adds.append((same, i))
                }
            } else if Py.eq(op.kind, s("update_visit")) {
                if let earlier = updated.first(where: { Py.eq($0.0, op.visitID) }) {
                    out.append("\(who): visit \(Py.str(op.visitID)) is already updated by "
                               + "ops[\(earlier.1)]; the second would replace the first")
                } else {
                    updated.append((op.visitID, i))
                }
            }
        }
        return out
    }
}
