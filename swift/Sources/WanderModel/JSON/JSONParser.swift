/// `json.loads` as CPython 3.13's scanner reads text, for the files wanderfill hashes or
/// rewrites.
///
/// With `.python` options it reads what `json.loads` reads with its defaults:
///
/// - `NaN`, `Infinity` and `-Infinity` are floats;
/// - a number with a fraction or an exponent is a float, any other an integer of any size
///   up to Python's 4300 digits;
/// - a raw control character inside a string is refused (`strict=True`);
/// - an escaped surrogate pair joins into one code point, and half of one stays a lone
///   surrogate (`JSONString.codePoints`);
/// - a repeated key keeps its first position and its last value;
/// - a byte-order mark is refused, as `json.loads` refuses one on a `str`;
/// - 9,998 nested arrays or objects are read and one more is a `RecursionError`, measured on
///   CPython 3.13.5 (the C scanner's recursion guard).
///
/// `.strict` is `manifest.json_of`: a repeated key and the three constants are refused, with
/// its words, at the point in the text where Python's hooks refuse them.
///
/// Errors carry Python's message and position in code points. The parser keeps its own
/// stack, so 9,998 levels need no deep call stack.
public enum JSONParser {
    public struct Options: Sendable {
        /// `object_pairs_hook=no_repeats`: refused when the object closes.
        public var refuseRepeatedKeys = false
        /// `parse_constant=no_number`: `NaN`, `Infinity`, `-Infinity` refused.
        public var refuseConstants = false
        public var maxDepth = 9998

        public static let python = Options()
        public static let strict = Options(refuseRepeatedKeys: true, refuseConstants: true)
    }

    public static func parse(_ bytes: some Collection<UInt8>, _ options: Options = .python)
        throws(JSONReadError) -> JSONValue
    {
        try parse(codePoints: try decodeUTF8(Array(bytes)), options)
    }

    /// `json.loads(bytes)`: the encoding is found as `json.detect_encoding` finds it (a
    /// byte order mark, or where the zero bytes of the first characters are), and a UTF-8
    /// byte order mark is skipped. A body in UTF-16 or UTF-32 is decoded; what is cut
    /// short in them is refused in our own words, not CPython's.
    public static func loads(_ bytes: some Collection<UInt8>) throws(JSONReadError) -> JSONValue {
        let b = Array(bytes)
        func starts(_ prefix: [UInt8]) -> Bool { b.starts(with: prefix) }
        if starts([0, 0, 0xFE, 0xFF]) { return try parse(codePoints: try wide(b, 4, big: true, from: 4)) }
        if starts([0xFF, 0xFE, 0, 0]) { return try parse(codePoints: try wide(b, 4, big: false, from: 4)) }
        if starts([0xFE, 0xFF]) { return try parse(codePoints: try wide(b, 2, big: true, from: 2)) }
        if starts([0xFF, 0xFE]) { return try parse(codePoints: try wide(b, 2, big: false, from: 2)) }
        if starts([0xEF, 0xBB, 0xBF]) { return try parse(Array(b.dropFirst(3))) }
        if b.count >= 4 {
            if b[0] == 0 { return try parse(codePoints: try wide(b, b[1] != 0 ? 2 : 4, big: true, from: 0)) }
            if b[1] == 0 {
                return try parse(codePoints: try wide(b, b[2] != 0 || b[3] != 0 ? 2 : 4, big: false, from: 0))
            }
        } else if b.count == 2 {
            if b[0] == 0 { return try parse(codePoints: try wide(b, 2, big: true, from: 0)) }
            if b[1] == 0 { return try parse(codePoints: try wide(b, 2, big: false, from: 0)) }
        }
        return try parse(b)
    }

    /// UTF-16 or UTF-32 as code points, a lone surrogate passed through (`surrogatepass`).
    static func wide(_ b: [UInt8], _ width: Int, big: Bool, from: Int) throws(JSONReadError) -> [UInt32] {
        let name = "utf-\(width * 8)-\(big ? "be" : "le")"
        var out: [UInt32] = []
        var i = from
        func unit(_ at: Int) -> UInt32 {
            var v: UInt32 = 0
            for k in 0..<width { v = (v << 8) | UInt32(b[big ? at + k : at + width - 1 - k]) }
            return v
        }
        while i < b.count {
            guard i + width <= b.count else {
                throw .utf8(UTF8DecodeError(codec: name, bytes: b, start: i, end: b.count,
                                            reason: "truncated data"))
            }
            let u = unit(i)
            i += width
            if width == 2, (0xD800...0xDBFF).contains(u), i + 2 <= b.count,
               (0xDC00...0xDFFF).contains(unit(i))
            {
                out.append(0x10000 + ((u - 0xD800) << 10) + (unit(i) - 0xDC00))
                i += 2
            } else if width == 4, u > 0x10FFFF {
                throw .utf8(UTF8DecodeError(codec: name, bytes: b, start: i - 4, end: i,
                                            reason: "code point not in range(0x110000)"))
            } else {
                out.append(u)
            }
        }
        return out
    }

    public static func parse(_ text: String, _ options: Options = .python)
        throws(JSONReadError) -> JSONValue
    {
        try parse(codePoints: text.unicodeScalars.map(\.value), options)
    }

    public static func parse(codePoints: [UInt32], _ options: Options = .python)
        throws(JSONReadError) -> JSONValue
    {
        if codePoints.first == 0xFEFF {
            throw .decode(JSONDecodeError(msg: "Unexpected UTF-8 BOM (decode using utf-8-sig)",
                                          s: codePoints, pos: 0))
        }
        var p = Scanner(s: codePoints, options: options)
        p.skipWS()
        let v = try p.document()
        p.skipWS()
        if p.i != p.s.count { throw .decode(p.fail("Extra data", at: p.i)) }
        return v
    }

    /// Strict UTF-8, as `bytes.decode("utf-8")`, with CPython's error positions and words.
    package static func decodeUTF8(_ b: [UInt8]) throws(JSONReadError) -> [UInt32] {
        do {
            return try decodeUTF8(b, final: true).codePoints
        } catch {
            throw .utf8(error)
        }
    }

    /// `codecs.utf_8_decode(bytes, "strict", final)`: the code points, and how many bytes
    /// they took. With `final` false a character cut short at the end is no error: its
    /// bytes are left for the next call, as a file read a piece at a time needs. So are
    /// the first two bytes of a surrogate (`ED A0`...`ED BF`), which CPython leaves too
    /// and refuses with the next piece.
    package static func decodeUTF8(_ b: [UInt8], final: Bool) throws(UTF8DecodeError)
        -> (codePoints: [UInt32], consumed: Int)
    {
        var out: [UInt32] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            let c0 = b[i]
            if c0 < 0x80 { out.append(UInt32(c0)); i += 1; continue }
            // CPython's table: the lead byte fixes the length and the range of the second
            // byte, which is what keeps out overlongs, surrogates and anything past U+10FFFF.
            let need: Int, second: ClosedRange<UInt8>
            switch c0 {
            case 0xC2...0xDF: need = 1; second = 0x80...0xBF
            case 0xE0: need = 2; second = 0xA0...0xBF
            case 0xED: need = 2; second = 0x80...0x9F
            case 0xE1...0xEF: need = 2; second = 0x80...0xBF
            case 0xF0: need = 3; second = 0x90...0xBF
            case 0xF4: need = 3; second = 0x80...0x8F
            case 0xF1...0xF3: need = 3; second = 0x80...0xBF
            default:
                throw UTF8DecodeError(bytes: b, start: i, end: i + 1, reason: "invalid start byte")
            }
            var cp = UInt32(c0) & (need == 1 ? 0x1F : need == 2 ? 0x0F : 0x07)
            for k in 1...need {
                guard i + k < b.count else {
                    if !final { return (out, i) }
                    throw UTF8DecodeError(bytes: b, start: i, end: b.count,
                                          reason: "unexpected end of data")
                }
                let cb = b[i + k]
                let ok = k == 1 ? second.contains(cb) : (0x80...0xBF).contains(cb)
                guard ok else {
                    if !final, c0 == 0xED, k == 1, i + 2 == b.count, (0xA0...0xBF).contains(cb) {
                        return (out, i)
                    }
                    throw UTF8DecodeError(bytes: b, start: i, end: i + k,
                                          reason: "invalid continuation byte")
                }
                cp = (cp << 6) | UInt32(cb & 0x3F)
            }
            out.append(cp)
            i += need + 1
        }
        return (out, i)
    }
}

/// `UnicodeDecodeError` from `bytes.decode("utf-8")`, with CPython's message.
public struct UTF8DecodeError: Error, Equatable, CustomStringConvertible {
    public let start: Int
    public let end: Int
    public let reason: String
    let firstByte: UInt8
    let codec: String

    init(codec: String = "utf-8", bytes: [UInt8], start: Int, end: Int, reason: String) {
        self.start = start
        self.end = end
        self.reason = reason
        self.firstByte = bytes[start]
        self.codec = codec
    }

    public var description: String {
        if end - start == 1 {
            let h = String(firstByte, radix: 16)
            return "'\(codec)' codec can't decode byte 0x\(firstByte < 16 ? "0" + h : h) in "
                + "position \(start): \(reason)"
        }
        return "'\(codec)' codec can't decode bytes in position \(start)-\(end - 1): \(reason)"
    }
}

public enum JSONReadError: Error, Equatable, CustomStringConvertible {
    /// Not UTF-8: Python fails here, reading the file, before `json` sees the text.
    case utf8(UTF8DecodeError)
    case decode(JSONDecodeError)
    /// A `ValueError` that is not a `JSONDecodeError`, so it has no position: an integer of
    /// more than 4300 digits, or a refusal of `.strict`.
    case value(String)
    /// `RecursionError`: nested past the scanner's limit.
    case recursion(String)

    public var description: String {
        switch self {
        case .utf8(let e): return e.description
        case .decode(let e): return e.description
        case .value(let m), .recursion(let m): return m
        }
    }

    /// The Python exception's type name.
    public var pythonType: String {
        switch self {
        case .utf8: return "UnicodeDecodeError"
        case .decode: return "JSONDecodeError"
        case .value: return "ValueError"
        case .recursion: return "RecursionError"
        }
    }
}

/// `json.JSONDecodeError`: its `str()` is `"<msg>: line L column C (char P)"`.
public struct JSONDecodeError: Error, Equatable, CustomStringConvertible {
    public let msg: String
    public let pos: Int
    public let line: Int
    public let column: Int

    init(msg: String, s: [UInt32], pos: Int) {
        self.msg = msg
        self.pos = pos
        var line = 1, lastNL = -1
        for k in 0..<min(pos, s.count) where s[k] == 0x0A {
            line += 1
            lastNL = k
        }
        self.line = line
        self.column = pos - lastNL
    }

    public var description: String { "\(msg): line \(line) column \(column) (char \(pos))" }
}

private struct Scanner {
    let s: [UInt32]
    let options: JSONParser.Options
    var i = 0

    init(s: [UInt32], options: JSONParser.Options) {
        self.s = s
        self.options = options
    }

    func fail(_ msg: String, at pos: Int) -> JSONDecodeError {
        JSONDecodeError(msg: msg, s: s, pos: pos)
    }

    mutating func skipWS() {
        while i < s.count, s[i] == 0x20 || s[i] == 0x09 || s[i] == 0x0A || s[i] == 0x0D { i += 1 }
    }

    func at(_ k: Int) -> UInt32? { k < s.count ? s[k] : nil }

    func matches(_ word: String, at k: Int) -> Bool {
        var j = k
        for u in word.unicodeScalars {
            guard j < s.count, s[j] == u.value else { return false }
            j += 1
        }
        return true
    }

    /// An open container on the stack: an array, or an object with the key whose value
    /// is being read and every key so far. A struct that is changed where it stands, so
    /// that adding to a container never copies it: a list of a hundred thousand features
    /// would otherwise be copied a hundred thousand times.
    struct Frame {
        var isArray: Bool
        var items: [JSONValue] = []
        var object = JSONObject()
        var key: JSONString?
        var keys: [JSONString] = []
    }

    /// One value, with any number of containers inside it, without recursion.
    mutating func document() throws(JSONReadError) -> JSONValue {
        var stack: [Frame] = []
        // Each pass reads one value at `i` (whitespace before it already skipped), then
        // closes every container that ends after it.
        while true {
            var value: JSONValue
            guard let c = at(i) else { throw .decode(fail("Expecting value", at: i)) }
            if c == 0x5B || c == 0x7B {  // [ {
                if stack.count >= options.maxDepth {
                    let what = c == 0x5B ? "array" : "object"
                    throw .recursion("maximum recursion depth exceeded while decoding a JSON "
                                     + "\(what) from a unicode string")
                }
                i += 1
                skipWS()
                if c == 0x5B {
                    if at(i) == 0x5D {
                        i += 1
                        value = .array([])
                    } else {
                        stack.append(Frame(isArray: true))
                        continue
                    }
                } else {
                    if at(i) == 0x22 {
                        i += 1
                        let key = try string(start: i - 1)
                        try colon()
                        stack.append(Frame(isArray: false, key: key, keys: [key]))
                        continue
                    }
                    guard at(i) == 0x7D else {
                        throw .decode(fail("Expecting property name enclosed in double quotes",
                                           at: i))
                    }
                    i += 1
                    value = .object(JSONObject())
                }
            } else {
                value = try scalar(c)
            }

            // Put the value in its container, and close what ends here.
            while true {
                guard !stack.isEmpty else { return value }
                let top = stack.count - 1
                if stack[top].isArray {
                    stack[top].items.append(value)
                    skipWS()
                    if at(i) == 0x5D {
                        i += 1
                        value = .array(stack.removeLast().items)
                        continue  // closed: hand it to the container below
                    }
                    guard at(i) == 0x2C else { throw .decode(fail("Expecting ',' delimiter", at: i)) }
                    let comma = i
                    i += 1
                    skipWS()
                    if at(i) == 0x5D {
                        throw .decode(fail("Illegal trailing comma before end of array", at: comma))
                    }
                } else {
                    let key = stack[top].key!
                    stack[top].object[key] = value
                    skipWS()
                    if at(i) == 0x7D {
                        i += 1
                        let closed = stack.removeLast()
                        try checkRepeats(closed.keys)
                        value = .object(closed.object)
                        continue
                    }
                    guard at(i) == 0x2C else { throw .decode(fail("Expecting ',' delimiter", at: i)) }
                    let comma = i
                    i += 1
                    skipWS()
                    if at(i) == 0x7D {
                        throw .decode(fail("Illegal trailing comma before end of object", at: comma))
                    }
                    guard at(i) == 0x22 else {
                        throw .decode(fail("Expecting property name enclosed in double quotes",
                                           at: i))
                    }
                    i += 1
                    let next = try string(start: i - 1)
                    try colon()
                    stack[top].keys.append(next)
                    stack[top].key = next
                }
                break
            }
        }
    }

    /// `no_repeats`: the first key given twice, in the order the pairs came.
    func checkRepeats(_ keys: [JSONString]) throws(JSONReadError) {
        guard options.refuseRepeatedKeys else { return }
        var seen = Set<JSONString>()
        for k in keys where !seen.insert(k).inserted {
            throw .value("an object gives \(Py.r(.string(k))) twice")
        }
    }

    /// After a key: whitespace, `:`, whitespace.
    mutating func colon() throws(JSONReadError) {
        skipWS()
        guard at(i) == 0x3A else { throw .decode(fail("Expecting ':' delimiter", at: i)) }
        i += 1
        skipWS()
    }

    mutating func constant(_ word: String, _ v: Double) throws(JSONReadError) -> JSONValue {
        if options.refuseConstants { throw .value("\(word) is not a number") }
        i += word.unicodeScalars.count
        return .double(v)
    }

    mutating func scalar(_ c: UInt32) throws(JSONReadError) -> JSONValue {
        switch c {
        case 0x22:
            i += 1
            return .string(try string(start: i - 1))
        case 0x6E where matches("null", at: i): i += 4; return .null
        case 0x74 where matches("true", at: i): i += 4; return .bool(true)
        case 0x66 where matches("false", at: i): i += 5; return .bool(false)
        case 0x4E where matches("NaN", at: i): return try constant("NaN", .nan)
        case 0x49 where matches("Infinity", at: i): return try constant("Infinity", .infinity)
        case 0x2D where matches("-Infinity", at: i): return try constant("-Infinity", -.infinity)
        default:
            if let n = try number() { return n }
            throw .decode(fail("Expecting value", at: i))
        }
    }

    private func isDigit(_ k: Int) -> Bool {
        guard let c = at(k) else { return false }
        return c >= 0x30 && c <= 0x39
    }

    /// `(-?(?:0|[1-9][0-9]*))(\.[0-9]+)?([eE][-+]?[0-9]+)?`, or nil if nothing matches.
    mutating func number() throws(JSONReadError) -> JSONValue? {
        let start = i
        var k = i
        if at(k) == 0x2D { k += 1 }
        if at(k) == 0x30 {
            k += 1
        } else if let c = at(k), c >= 0x31, c <= 0x39 {
            while isDigit(k) { k += 1 }
        } else {
            return nil
        }
        var isFloat = false
        if at(k) == 0x2E, isDigit(k + 1) {
            k += 1
            while isDigit(k) { k += 1 }
            isFloat = true
        }
        if at(k) == 0x65 || at(k) == 0x45 {
            var e = k + 1
            if at(e) == 0x2B || at(e) == 0x2D { e += 1 }
            if isDigit(e) {
                while isDigit(e) { e += 1 }
                k = e
                isFloat = true
            }
        }
        var text = String.UnicodeScalarView()
        for cp in s[start..<k] { text.append(Unicode.Scalar(cp)!) }
        let str = String(text)
        i = k
        if isFloat {
            // Swift's Double(String) rounds correctly, as Python's float() does, and gives
            // infinity for an exponent past the range, as Python does.
            return .double(Double(str)!)
        }
        if let n = Int(str) { return .int(n) }
        let digits = str.hasPrefix("-") ? str.count - 1 : str.count
        if digits > 4300 {
            throw .value("Exceeds the limit (4300 digits) for integer string conversion: "
                         + "value has \(digits) digits; use sys.set_int_max_str_digits() to "
                         + "increase the limit")
        }
        return .bigInt(str)
    }

    func hex4(_ k: Int) -> UInt32? {
        guard k + 4 <= s.count else { return nil }
        var v: UInt32 = 0
        for c in s[k..<(k + 4)] {
            v <<= 4
            switch c {
            case 0x30...0x39: v |= c - 0x30
            case 0x61...0x66: v |= c - 0x61 + 10
            case 0x41...0x46: v |= c - 0x41 + 10
            default: return nil
            }
        }
        return v
    }

    /// `i` is just past the opening quote; `start` is the quote.
    mutating func string(start: Int) throws(JSONReadError) -> JSONString {
        var out: [UInt32] = []
        while true {
            guard let c = at(i) else {
                throw .decode(fail("Unterminated string starting at", at: start))
            }
            if c == 0x22 { i += 1; break }
            if c < 0x20 { throw .decode(fail("Invalid control character at", at: i)) }
            if c != 0x5C { out.append(c); i += 1; continue }
            guard let e = at(i + 1) else {
                throw .decode(fail("Unterminated string starting at", at: start))
            }
            switch e {
            case 0x22: out.append(0x22)
            case 0x5C: out.append(0x5C)
            case 0x2F: out.append(0x2F)
            case 0x62: out.append(0x08)
            case 0x66: out.append(0x0C)
            case 0x6E: out.append(0x0A)
            case 0x72: out.append(0x0D)
            case 0x74: out.append(0x09)
            case 0x75:
                guard var u = hex4(i + 2) else {
                    throw .decode(fail("Invalid \\uXXXX escape", at: i + 1))
                }
                i += 6
                if (0xD800...0xDBFF).contains(u), at(i) == 0x5C, at(i + 1) == 0x75 {
                    guard let u2 = hex4(i + 2) else {
                        throw .decode(fail("Invalid \\uXXXX escape", at: i + 1))
                    }
                    if (0xDC00...0xDFFF).contains(u2) {
                        u = 0x10000 + ((u - 0xD800) << 10) + (u2 - 0xDC00)
                        i += 6
                    }
                }
                out.append(u)
                continue
            default:
                throw .decode(fail("Invalid \\escape", at: i))
            }
            i += 2
        }
        return JSONString.from(codePoints: out)
    }
}
