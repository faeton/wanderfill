/// The plan file as Python's `plan/model.py` holds it: the wire model (docs/swift-rebuild.md,
/// section 5).
///
/// A plan on disk may hold any JSON value in any field: `show` opens a plan that is wrong
/// and `validate` says what is wrong with it. So the wire model keeps every field as a
/// `JSONValue`, in the dataclass's field order, with the dataclass's defaults, and writes it
/// back byte for byte. What `apply` and `check` may run is the executable model, which only
/// `validate` produces (not yet ported).

/// A Python dataclass's `__init__(**kwargs)`: its fields in order, their defaults, and the
/// `TypeError`s it raises.
struct Dataclass: Sendable {
    let qualname: String
    let fields: [(name: String, defaultValue: (@Sendable () -> JSONValue)?)]

    /// `Cls(**object)`, or the `TypeError` Python raises: the first unexpected keyword in
    /// the order given, else the required fields missing.
    func make(_ kwargs: [(key: JSONString, value: JSONValue)]) throws(PyError) -> [JSONValue] {
        var given: [String: JSONValue] = [:]
        let names = Set(fields.map(\.name))
        for (k, v) in kwargs {
            let name = Py.text(k)
            guard case .text = k, names.contains(name) else {
                throw PyError("TypeError",
                              "\(qualname)() got an unexpected keyword argument '\(name)'")
            }
            given[name] = v
        }
        let missing = fields.filter { given[$0.name] == nil && $0.defaultValue == nil }.map(\.name)
        if !missing.isEmpty {
            let quoted = missing.map { "'\($0)'" }
            let list = quoted.count == 1 ? quoted[0]
                : quoted.dropLast().joined(separator: ", ") + " and " + quoted.last!
            let noun = missing.count == 1 ? "argument" : "arguments"
            throw PyError("TypeError",
                          "\(qualname)() missing \(missing.count) required positional \(noun): \(list)")
        }
        return fields.map { given[$0.name] ?? $0.defaultValue!() }
    }

    func object(_ values: [JSONValue]) -> JSONObject {
        var o = JSONObject()
        for (f, v) in zip(fields, values) { o[f.name] = v }
        return o
    }
}

public struct WireOp: Sendable, Equatable {
    static let shape = Dataclass(qualname: "Op.__init__", fields: [
        ("kind", nil),
        ("bucket", { .string(JSONString("review")) }),
        ("region", { .null }), ("visit_id", { .null }), ("series", { .null }),
        ("item", { .null }), ("date_from", { .null }), ("date_to", { .null }),
        ("quality", { .null }),
        ("regions", { .array([]) }),
        ("allow_vaguer", { .bool(false) }),
        ("label", { .string(JSONString("")) }),
        ("confidence", { .double(0.0) }),
        ("method", { .string(JSONString("")) }),
        ("evidence", { .array([]) }),
        ("proof", { .array([]) }),
    ])

    /// In `Op`'s field order.
    public private(set) var values: [JSONValue]

    public init(_ object: JSONObject) throws(PyError) {
        values = try Self.shape.make(object.entries)
    }

    public subscript(_ name: String) -> JSONValue {
        values[Self.shape.fields.firstIndex { $0.name == name }!]
    }

    public var kind: JSONValue { values[0] }
    public var bucket: JSONValue { values[1] }
    public var region: JSONValue { values[2] }
    public var visitID: JSONValue { values[3] }
    public var series: JSONValue { values[4] }
    public var item: JSONValue { values[5] }
    public var dateFrom: JSONValue { values[6] }
    public var dateTo: JSONValue { values[7] }
    public var quality: JSONValue { values[8] }
    public var regions: JSONValue { values[9] }
    public var allowVaguer: JSONValue { values[10] }
    public var label: JSONValue { values[11] }
    public var proof: JSONValue { values[15] }

    /// `dataclasses.asdict(op)`
    public var json: JSONValue { .object(Self.shape.object(values)) }
}

public struct WirePlan: Sendable, Equatable {
    public static let schema = 1

    /// `Plan.__init__`'s fields. `created` defaults to now, from `now()` given to `load`.
    static func shape(now: @escaping @Sendable () -> String) -> Dataclass {
        Dataclass(qualname: "Plan.__init__", fields: [
            ("account", nil),
            ("ops", { .array([]) }),
            ("basis", { .object(JSONObject()) }),
            ("sources", { .array([]) }),
            ("params", { .object(JSONObject()) }),
            ("created", { .string(JSONString(now())) }),
            ("schema", { .int(1) }),
            ("tool", { .string(JSONString("wanderfill/0.1.0")) }),
        ])
    }

    public var account: JSONValue
    public var ops: [WireOp]
    public var basis: JSONValue
    public var sources: JSONValue
    public var params: JSONValue
    public var created: JSONValue
    public var schema: JSONValue
    public var tool: JSONValue

    /// `dataclasses.asdict(plan)`
    public var json: JSONValue {
        var o = JSONObject()
        o["account"] = account
        o["ops"] = .array(ops.map(\.json))
        o["basis"] = basis
        o["sources"] = sources
        o["params"] = params
        o["created"] = created
        o["schema"] = schema
        o["tool"] = tool
        return .object(o)
    }

    /// `Plan.to_json()`: the bytes of a plan file.
    public func encoded() throws(JSONEncodeError) -> [UInt8] {
        try JSONWriter.encode(json, .plan)
    }

    /// `Plan(ops=ops, **raw)` from an object whose `ops` are already made.
    init(ops: [WireOp], rest: [(key: JSONString, value: JSONValue)],
         now: @escaping @Sendable () -> String) throws(PyError)
    {
        let v = try Self.shape(now: now).make([(JSONString("ops"), .array([]))] + rest)
        account = v[0]; self.ops = ops; basis = v[2]; sources = v[3]; params = v[4]
        created = v[5]; schema = v[6]; tool = v[7]
    }

    /// A plan made from `asdict` fields, as the recorder and tests give it.
    public init(fields: JSONObject, now: @escaping @Sendable () -> String = PythonClock.utcNowISO)
        throws(PyError)
    {
        var ops: [WireOp] = []
        var rest: [(key: JSONString, value: JSONValue)] = []
        for e in fields.entries {
            if e.key == JSONString("ops"), case .array(let items) = e.value {
                for item in items {
                    guard case .object(let o) = item else {
                        throw PyError("TypeError", "an op is not an object")
                    }
                    ops.append(try WireOp(o))
                }
            } else {
                rest.append(e)
            }
        }
        try self.init(ops: ops, rest: rest, now: now)
    }
}

/// Why `Plan.load` gave no plan.
public enum PlanLoadError: Error, Equatable, CustomStringConvertible {
    /// `PlanInvalid`, with Python's words.
    case invalid(String)
    /// An exception `Plan.load` does not catch, such as `RecursionError`: in Python, a
    /// traceback.
    case uncaught(PyError)

    public var description: String {
        switch self {
        case .invalid(let m): return m
        case .uncaught(let e): return e.description
        }
    }
}

extension WirePlan {
    /// `Plan.load(path)` on the bytes of the file, with `path` as Python would print it.
    ///
    /// Only the shape is checked, as in Python: a file that is not JSON, has a field this
    /// version does not know, or lacks its account.
    ///
    /// Read on `DeepStack`: a file can nest a value deeper than a thread's stack can let go
    /// of, and what is refused or left out of the plan is let go of there. A deep value the
    /// plan keeps (in `basis`, say) is the holder's to let go of on `DeepStack` too.
    public static func load(_ bytes: [UInt8], path: String,
                            now: @escaping @Sendable () -> String = PythonClock.utcNowISO)
        throws(PlanLoadError) -> WirePlan
    {
        try DeepStack.run { () throws(PlanLoadError) in try loadHere(bytes, path: path, now: now) }
    }

    private static func loadHere(_ bytes: [UInt8], path: String,
                                 now: @escaping @Sendable () -> String) throws(PlanLoadError) -> WirePlan
    {
        let cps: [UInt32]
        do {
            cps = try JSONParser.decodeUTF8(bytes)
        } catch {
            throw .invalid("\(path): not a readable plan file (\(error))")
        }
        let raw: JSONValue
        do {
            // read_text() reads with universal newlines: \r\n and \r become \n.
            raw = try JSONParser.parse(codePoints: universalNewlines(cps))
        } catch {
            if case .recursion(let m) = error { throw .uncaught(PyError("RecursionError", m)) }
            throw .invalid("\(path): not a readable plan file (\(error))")
        }
        guard case .object(let obj) = raw else {
            throw .invalid("\(path): a plan file is a JSON object, not \(Py.typeName(raw))")
        }
        var rest = obj
        let rawOps = rest["ops"] ?? .array([])
        rest["ops"] = nil
        guard case .array(let items) = rawOps else {
            throw .invalid("\(path): 'ops' must be a list, not \(Py.typeName(rawOps))")
        }
        var ops: [WireOp] = []
        do throws(PyError) {
            for (i, item) in items.enumerated() {
                guard case .object(let o) = item else {
                    throw PyError("PlanInvalid", "ops[\(i)] is not an object")
                }
                ops.append(try WireOp(o))
            }
            return try WirePlan(ops: ops, rest: rest.entries, now: now)
        } catch {
            throw .invalid("\(path): \(error.message)")
        }
    }

    static func universalNewlines(_ s: [UInt32]) -> [UInt32] {
        guard s.contains(0x0D) else { return s }
        var out: [UInt32] = []
        out.reserveCapacity(s.count)
        var i = 0
        while i < s.count {
            if s[i] == 0x0D {
                out.append(0x0A)
                if i + 1 < s.count, s[i + 1] == 0x0A { i += 1 }
            } else {
                out.append(s[i])
            }
            i += 1
        }
        return out
    }
}

/// `dt.datetime.now(dt.timezone.utc).isoformat()`: microseconds only when not zero.
public enum PythonClock {
    @Sendable public static func utcNowISO() -> String {
        let t = timeOfDayUTC()
        return isoformat(seconds: t.seconds, micro: t.micro)
    }

    static func isoformat(seconds: Int, micro: Int) -> String {
        let days = seconds >= 0 ? seconds / 86400 : (seconds - 86399) / 86400
        let rem = seconds - days * 86400
        let d = Day.fromEpochDays(days)
        func p(_ n: Int, _ w: Int) -> String {
            let s = String(n)
            return String(repeating: "0", count: max(0, w - s.count)) + s
        }
        var out = "\(p(d.year, 4))-\(p(d.month, 2))-\(p(d.day, 2))T"
            + "\(p(rem / 3600, 2)):\(p(rem % 3600 / 60, 2)):\(p(rem % 60, 2))"
        if micro != 0 { out += ".\(p(micro, 6))" }
        return out + "+00:00"
    }
}
