/// A JSON value as Python's `json` module holds it.
///
/// Byte parity with the Python package (docs/swift-rebuild.md, R4 and section 6.2) needs a
/// model that keeps everything `json.loads` keeps and `json.dumps` writes back:
///
/// - integers and floats are different values: `1` and `1.0` encode differently;
/// - an integer too large for `Int` is still an integer (Python's are unbounded);
/// - an object keeps its keys in the order they were first seen, and a repeated key keeps
///   that first position with its last value, as `dict(pairs)` does;
/// - a string can hold half a surrogate pair, which `json.loads` accepts from a `\ud800`
///   escape and which no Swift `String` can hold (`JSONString`).
///
/// `Foundation.JSONSerialization` and `JSONEncoder` keep none of this, so nothing that is
/// hashed or written byte for byte goes through them.
public enum JSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case int(Int)
    /// An integer outside `Int`, as its decimal digits with an optional leading `-`.
    case bigInt(String)
    case double(Double)
    case string(JSONString)
    case array([JSONValue])
    case object(JSONObject)
}

/// A string as Python holds one: a sequence of code points, where a lone surrogate
/// (U+D800...U+DFFF) is a code point like any other.
///
/// Almost every string is valid Unicode and is kept as a Swift `String`. Only a string with
/// a lone surrogate is kept as code points.
public enum JSONString: Sendable, Hashable {
    case text(String)
    case codePoints([UInt32])

    public init(_ s: String) { self = .text(s) }

    /// Equal code point by code point, as Python compares `str`. Swift's `String ==` calls
    /// canonically equivalent strings equal, so `"é"` and `"e\u{301}"` would be one key of
    /// an object, where Python keeps two.
    public static func == (a: JSONString, b: JSONString) -> Bool {
        switch (a, b) {
        case let (.text(x), .text(y)): return x.unicodeScalars.elementsEqual(y.unicodeScalars)
        default: return a.codePointArray == b.codePointArray
        }
    }

    public func hash(into h: inout Hasher) {
        switch self {
        case .text(let s): for u in s.unicodeScalars { h.combine(u.value) }
        case .codePoints(let cps): for cp in cps { h.combine(cp) }
        }
    }

    /// Python's order for `sort_keys`: by code point, which is not Swift's `String.<`
    /// (that one compares canonically equivalent strings as equal).
    public static func pythonLess(_ a: JSONString, _ b: JSONString) -> Bool {
        switch (a, b) {
        case let (.text(x), .text(y)):
            return x.unicodeScalars.lexicographicallyPrecedes(y.unicodeScalars) { $0.value < $1.value }
        default:
            return a.codePointArray.lexicographicallyPrecedes(b.codePointArray)
        }
    }

    public var codePointArray: [UInt32] {
        switch self {
        case .text(let s): return s.unicodeScalars.map(\.value)
        case .codePoints(let cps): return cps
        }
    }

    /// The text, if it is valid Unicode.
    public var string: String? {
        if case .text(let s) = self { return s }
        return nil
    }

    /// Build from code points, keeping a `String` when every one is a scalar.
    public static func from(codePoints cps: [UInt32]) -> JSONString {
        var s = String.UnicodeScalarView()
        for cp in cps {
            guard let scalar = Unicode.Scalar(cp) else { return .codePoints(cps) }
            s.append(scalar)
        }
        return .text(String(s))
    }
}

/// An object: keys in insertion order, each key once.
public struct JSONObject: Sendable, Hashable {
    public private(set) var entries: [(key: JSONString, value: JSONValue)] = []
    private var index: [JSONString: Int] = [:]

    public init() {}

    public init(_ pairs: [(String, JSONValue)]) {
        for (k, v) in pairs { self[JSONString(k)] = v }
    }

    public var count: Int { entries.count }

    /// Setting an existing key keeps its position and replaces its value, as a Python
    /// `dict` does.
    public subscript(key: JSONString) -> JSONValue? {
        get { index[key].map { entries[$0].value } }
        set {
            if let i = index[key] {
                if let v = newValue {
                    entries[i].value = v
                } else {
                    entries.remove(at: i)
                    index = [:]
                    for (j, e) in entries.enumerated() { index[e.key] = j }
                }
            } else if let v = newValue {
                index[key] = entries.count
                entries.append((key, v))
            }
        }
    }

    public subscript(key: String) -> JSONValue? {
        get { self[JSONString(key)] }
        set { self[JSONString(key)] = newValue }
    }

    public static func == (a: JSONObject, b: JSONObject) -> Bool {
        // Python's dict equality ignores order.
        guard a.count == b.count else { return false }
        for (k, v) in a.entries where b[k] != v { return false }
        return true
    }

    public func hash(into h: inout Hasher) {
        h.combine(count)
    }
}
