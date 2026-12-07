/// `json.dumps` as CPython writes, one `JSONDialect` per producer in docs/swift-rebuild.md
/// section 6.1.
///
/// Never `Foundation.JSONEncoder`: it writes floats, escapes and key order its own way.
public struct JSONDialect: Sendable, Equatable {
    /// `indent=`: nil is one line; 0 is a newline per item with no indentation.
    public var indent: Int?
    public var itemSeparator: String
    public var keySeparator: String
    public var sortKeys: Bool
    public var ensureASCII: Bool
    public var allowNaN: Bool
    /// What `str.encode("utf-8", errors)` does with a lone surrogate the text still holds,
    /// when `ensureASCII` is off: `strict` refuses, `backslashreplace` writes `\udxxx`.
    public var backslashReplace: Bool
    public var trailingNewline: Bool

    public init(indent: Int? = nil, separators: (String, String)? = nil, sortKeys: Bool = false,
                ensureASCII: Bool = true, allowNaN: Bool = true, backslashReplace: Bool = false,
                trailingNewline: Bool = false) {
        self.indent = indent
        // json.dumps: (", ", ": ") on one line, ("," , ": ") with an indent.
        let seps = separators ?? (indent == nil ? (", ", ": ") : (",", ": "))
        self.itemSeparator = seps.0
        self.keySeparator = seps.1
        self.sortKeys = sortKeys
        self.ensureASCII = ensureASCII
        self.allowNaN = allowNaN
        self.backslashReplace = backslashReplace
        self.trailingNewline = trailingNewline
    }

    public static func == (a: JSONDialect, b: JSONDialect) -> Bool {
        a.indent == b.indent && a.itemSeparator == b.itemSeparator
            && a.keySeparator == b.keySeparator && a.sortKeys == b.sortKeys
            && a.ensureASCII == b.ensureASCII && a.allowNaN == b.allowNaN
            && a.backslashReplace == b.backslashReplace && a.trailingNewline == b.trailingNewline
    }

    // -- the producers --------------------------------------------------------------------

    /// A plan file: `json.dumps(asdict(plan), indent=1, ensure_ascii=False)`.
    public static let plan = JSONDialect(indent: 1, ensureASCII: false)
    /// A trips or series list as stored: `indent=1, ensure_ascii=False, allow_nan=False`.
    public static let list = JSONDialect(indent: 1, ensureASCII: false, allowNaN: false)
    /// `manifest.canonical`: the list digest and every answer's binding.
    public static let canonical = JSONDialect(separators: (",", ":"), sortKeys: true,
                                              ensureASCII: false, allowNaN: false)
    /// The preimage of `Op.key`, `Op.legacy_key` and `fingerprint`: `sort_keys=True` and
    /// every other argument at its default.
    public static let hashMaterial = JSONDialect(sortKeys: true)
    /// One journal line: `json.dumps(entry, ensure_ascii=False, default=str) + "\n"`,
    /// encoded with `backslashreplace`.
    public static let journal = JSONDialect(ensureASCII: false, backslashReplace: true,
                                            trailingNewline: true)
    /// The snapshot and verify files: `indent=1, default=str`.
    public static let report = JSONDialect(indent: 1)
    /// An answers file written by `trips answer` or `series answer`.
    public static let answers = JSONDialect(indent: 1, ensureASCII: false)
    /// `stats.json` from `share`.
    public static let stats = JSONDialect(indent: 1, ensureASCII: false, trailingNewline: true)
    /// `regions_json` in a trip's POST body: `json.dumps(list(regions))`.
    public static let requestBody = JSONDialect()
}

public enum JSONEncodeError: Error, Equatable, CustomStringConvertible {
    case nanNotAllowed(Double)
    /// A lone surrogate where the output is strict UTF-8 (Python: UnicodeEncodeError), with
    /// its position in the text in code points.
    case surrogateNotEncodable(UInt32, position: Int)
    /// A run of them, which Python names as one range.
    case surrogatesNotEncodable(from: Int, to: Int)

    public var description: String {
        switch self {
        case .nanNotAllowed(let d):
            return "Out of range float values are not JSON compliant: \(PythonFloat.repr(d))"
        case let .surrogateNotEncodable(cp, position):
            return "'utf-8' codec can't encode character '\\u\(hex4(cp))' in position "
                + "\(position): surrogates not allowed"
        case let .surrogatesNotEncodable(from, to):
            return "'utf-8' codec can't encode characters in position \(from)-\(to): "
                + "surrogates not allowed"
        }
    }
}

public enum JSONWriter {
    public static func encode(_ v: JSONValue, _ d: JSONDialect) throws(JSONEncodeError) -> [UInt8] {
        var w = Writer(d: d)
        try w.value(v, level: 0)
        if d.trailingNewline { w.out.append(0x0A) }
        return w.out
    }

    /// The text as Python's `json.dumps` returns it, for messages and tests. Only valid
    /// UTF-8 output can be a `String`.
    public static func string(_ v: JSONValue, _ d: JSONDialect) throws(JSONEncodeError) -> String {
        String(decoding: try encode(v, d), as: UTF8.self)
    }
}

func hex4(_ cp: UInt32) -> String {
    let h = String(cp, radix: 16)
    return String(repeating: "0", count: max(0, 4 - h.count)) + h
}

private struct Writer {
    let d: JSONDialect
    var out: [UInt8] = []
    /// Code points written so far: the position Python's UnicodeEncodeError names.
    var textPos = 0

    init(d: JSONDialect) {
        self.d = d
        out.reserveCapacity(4096)
    }

    /// ASCII only, so one byte is one code point.
    mutating func ascii(_ s: String) {
        out.append(contentsOf: s.utf8)
        textPos += s.utf8.count
    }

    mutating func byte(_ b: UInt8) {
        out.append(b)
        textPos += 1
    }

    mutating func newline(_ level: Int) {
        guard let ind = d.indent else { return }
        byte(0x0A)
        for _ in 0..<(ind * level) { byte(0x20) }
    }

    mutating func value(_ v: JSONValue, level: Int) throws(JSONEncodeError) {
        switch v {
        case .null: ascii("null")
        case .bool(let b): ascii(b ? "true" : "false")
        case .int(let n): ascii(String(n))
        case .bigInt(let s): ascii(s)
        case .double(let x):
            if !x.isFinite {
                guard d.allowNaN else { throw .nanNotAllowed(x) }
                ascii(x.isNaN ? "NaN" : (x > 0 ? "Infinity" : "-Infinity"))
            } else {
                ascii(PythonFloat.repr(x))
            }
        case .string(let s): try string(s)
        case .array(let items):
            if items.isEmpty { ascii("[]"); return }
            byte(0x5B)
            newline(level + 1)
            for (k, item) in items.enumerated() {
                if k > 0 {
                    ascii(d.itemSeparator)
                    newline(level + 1)
                }
                try value(item, level: level + 1)
            }
            newline(level)
            byte(0x5D)
        case .object(let obj):
            if obj.count == 0 { ascii("{}"); return }
            var entries = obj.entries
            if d.sortKeys {
                entries.sort { JSONString.pythonLess($0.key, $1.key) }
            }
            byte(0x7B)
            newline(level + 1)
            for (k, e) in entries.enumerated() {
                if k > 0 {
                    ascii(d.itemSeparator)
                    newline(level + 1)
                }
                try string(e.key)
                ascii(d.keySeparator)
                try value(e.value, level: level + 1)
            }
            newline(level)
            byte(0x7D)
        }
    }

    mutating func uEscape(_ cp: UInt32) {
        ascii("\\u")
        ascii(hex4(cp))
    }

    mutating func string(_ s: JSONString) throws(JSONEncodeError) {
        byte(0x22)
        switch s {
        case .text(let t):
            for scalar in t.unicodeScalars { try codePoint(scalar.value) }
        case .codePoints(let cps):
            for (k, cp) in cps.enumerated() {
                do throws(JSONEncodeError) {
                    try codePoint(cp)
                } catch {
                    // Python names the whole run of surrogates that cannot be encoded.
                    var run = 1
                    while k + run < cps.count, (0xD800...0xDFFF).contains(cps[k + run]) { run += 1 }
                    if run > 1, case .surrogateNotEncodable(_, let pos) = error {
                        throw .surrogatesNotEncodable(from: pos, to: pos + run - 1)
                    }
                    throw error
                }
            }
        }
        byte(0x22)
    }

    mutating func codePoint(_ cp: UInt32) throws(JSONEncodeError) {
        switch cp {
        case 0x22: ascii("\\\"")
        case 0x5C: ascii("\\\\")
        case 0x0A: ascii("\\n")
        case 0x0D: ascii("\\r")
        case 0x09: ascii("\\t")
        case 0x08: ascii("\\b")
        case 0x0C: ascii("\\f")
        case 0..<0x20: uEscape(cp)
        case 0x20..<0x7F: byte(UInt8(cp))
        default:
            if d.ensureASCII {
                if cp >= 0x10000 {
                    let v = cp - 0x10000
                    uEscape(0xD800 | (v >> 10))
                    uEscape(0xDC00 | (v & 0x3FF))
                } else {
                    uEscape(cp)  // 0x7F and up, lone surrogates included
                }
            } else if (0xD800...0xDFFF).contains(cp) {
                // ensure_ascii=False keeps it raw in the text; encoding it is what fails.
                guard d.backslashReplace else { throw .surrogateNotEncodable(cp, position: textPos) }
                uEscape(cp)
            } else {
                var buf: [UInt8] = []
                UTF8.encode(Unicode.Scalar(cp)!) { buf.append($0) }
                out.append(contentsOf: buf)
                textPos += 1
            }
        }
    }
}
