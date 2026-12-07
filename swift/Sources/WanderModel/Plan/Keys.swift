/// `Op.key`, `Op.legacy_key`, `basis_of` and `fingerprint` from `plan/model.py`
/// (docs/swift-rebuild.md, section 6.3). These are hash preimages: the journal finds a done
/// op by its key and names its file by the plan's fingerprint, so a Swift run and a Python
/// run of one plan must make the same bytes, from whatever the plan holds.

extension Py {
    /// `for x in v`: a list's items, a dict's keys, a string's characters.
    static func iterate(_ v: JSONValue) throws(PyError) -> [JSONValue] {
        switch v {
        case .array(let a): return a
        case .object(let o): return o.entries.map { .string($0.key) }
        case .string(let s): return s.codePointArray.map { .string(.from(codePoints: [$0])) }
        default: throw PyError("TypeError", "'\(typeName(v))' object is not iterable")
        }
    }

    /// `d.get(key, default)` on something that must be a dict.
    static func get(_ d: JSONValue, _ key: String, _ fallback: JSONValue = .null)
        throws(PyError) -> JSONValue
    {
        guard case .object(let o) = d else {
            throw PyError("AttributeError", "'\(typeName(d))' object has no attribute 'get'")
        }
        return o[key] ?? fallback
    }

    /// `sorted(items)`
    static func sorted(_ items: [JSONValue]) throws(PyError) -> [JSONValue] {
        try PySort.sorted(items) { (a, b) throws(PyError) in try lt(a, b) }
    }

    static func digitsOnly(_ s: JSONString) -> Bool {
        let cps = s.codePointArray
        return !cps.isEmpty && cps.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// `str(v)` as a string value: a string stays itself, lone surrogates included.
    static func strValue(_ v: JSONValue) -> JSONString {
        if case .string(let s) = v { return s }
        return JSONString(repr(v))
    }

    static func isInt(_ v: JSONValue) -> Bool {
        switch v {
        case .int, .bigInt: return true
        default: return false
        }
    }
}

public enum OpKeys {
    /// `TRIP_REGION_FIELDS`
    public static let tripRegionFields = ["id", "quality", "hidden",
                                          "year_from", "month_from", "day_from",
                                          "year_to", "month_to", "day_to"]

    /// `_number`: an int, or the digits of one (at most 10 of them), or nil.
    static func number(_ v: JSONValue) -> JSONValue? {
        if Py.isInt(v) { return v }
        if case .string(let s) = v, s.codePointArray.count <= 10, Py.digitsOnly(s) {
            return .int(Int(Py.text(s))!)
        }
        return nil
    }

    /// `_part`: absent, null and empty are None; digits are their number.
    static func part(_ v: JSONValue) -> JSONValue {
        if case .null = v { return .null }
        if case .string(let s) = v, s.codePointArray.isEmpty { return .null }
        return number(v) ?? v
    }

    /// `_region_row`
    static func regionRow(_ r: JSONValue) throws(PyError) -> [JSONValue] {
        var row: [JSONValue] = []
        for f in tripRegionFields { row.append(part(try Py.get(r, f))) }
        if !Py.truthy(row[2]) { row[2] = .int(0) }  // row["hidden"] or 0
        return row
    }

    /// `_ids_and_qualities`: sorted `(id, quality)` pairs.
    static func idsAndQualities(_ op: WireOp) throws(PyError) -> [JSONValue] {
        var pairs: [JSONValue] = []
        for r in try Py.iterate(op.regions) {
            pairs.append(.array([try Py.get(r, "id", .int(0)), try Py.get(r, "quality")]))
        }
        return try Py.sorted(pairs)
    }

    /// `_hash`: SHA-256 of the sorted, ASCII-escaped JSON of the write, 16 hex digits.
    static func hash(_ op: WireOp, _ regions: [JSONValue]) -> String {
        let material: JSONValue = .array([op.kind, op.region, op.visitID, op.series, op.item,
                                          op.dateFrom, op.dateTo, op.quality, op.allowVaguer,
                                          .array(regions)])
        // hashMaterial escapes everything to ASCII and allows NaN: it cannot fail.
        let bytes = try! JSONWriter.encode(material, .hashMaterial)
        return String(Digest.sha256Hex(bytes).prefix(16))
    }

    /// `Op.key`
    public static func key(_ op: WireOp) throws(PyError) -> String {
        if case .string(let k) = op.kind, k == JSONString("create_trip") {
            var keyed: [(row: [JSONValue], key: JSONValue)] = []
            for r in try Py.iterate(op.regions) {
                let row = try regionRow(r)
                // json.dumps(row): defaults, so ASCII and NaN allowed; it cannot fail.
                let text = try! JSONWriter.string(.array(row), .requestBody)
                keyed.append((row, .array([row[0], .string(JSONString(text))])))
            }
            let sorted = try PySort.sorted(keyed) { (a, b) throws(PyError) in
                try Py.lt(a.key, b.key)
            }
            return hash(op, sorted.map { .array($0.row) })
        }
        return hash(op, try idsAndQualities(op))
    }

    /// `Op.legacy_key`: trips only.
    public static func legacyKey(_ op: WireOp) throws(PyError) -> String? {
        guard case .string(let k) = op.kind, k == JSONString("create_trip") else { return nil }
        return hash(op, try idsAndQualities(op))
    }
}

public enum Basis {
    /// `basis_of(snapshot, regions)`: the live state a plan may assume.
    public static func of(snapshot: JSONValue, regions: [JSONValue]) throws(PyError) -> JSONValue {
        var unique: [JSONValue] = []
        for r in regions where !unique.contains(where: { Py.eq($0, r) }) { unique.append(r) }
        let touched = try Py.sorted(unique)

        let visits = try Py.get(snapshot, "visits", .object(JSONObject()))
        var out = JSONObject()
        out["visited"] = .array(try Py.sorted(
            try Py.iterate(try Py.get(snapshot, "visited_regions", .array([])))))
        out["dare"] = .array(try Py.sorted(
            try Py.iterate(try Py.get(snapshot, "visited_dare", .array([])))))
        var byRegion = JSONObject()
        for r in touched {
            let name = Py.str(r)
            var rows: [JSONValue] = []
            for v in try Py.iterate(try Py.get(visits, name, .array([]))) {
                rows.append(.array([
                    try Py.get(v, "id"),
                    .string(Py.strValue(try Py.get(v, "date_from"))),
                    .string(Py.strValue(try Py.get(v, "date_to"))),
                    try Py.get(v, "quality"),
                ]))
            }
            byRegion[name] = .array(try Py.sorted(rows))
        }
        out["visits"] = .object(byRegion)
        if case .object(let snap) = snapshot, let tcc = snap["visited_tcc"] {
            out["tcc"] = .array(try Py.sorted(try Py.iterate(tcc)))
        }
        return .object(out)
    }

    /// `fingerprint(state)`: 32 hex digits.
    public static func fingerprint(_ state: JSONValue) -> String {
        let bytes = try! JSONWriter.encode(state, .hashMaterial)
        return String(Digest.sha256Hex(bytes).prefix(32))
    }
}
