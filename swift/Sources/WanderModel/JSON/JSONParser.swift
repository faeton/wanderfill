/// `json.loads` as CPython's scanner reads text, for the files wanderfill hashes or rewrites.
///
/// What it accepts and what it returns follow `json.loads` with its defaults:
///
/// - `NaN`, `Infinity` and `-Infinity` are read as floats;
/// - a number with a fraction or an exponent is a float, any other an integer of any size
///   (up to Python's 4300-digit limit);
/// - a raw control character inside a string is refused (`strict=True`);
/// - `😀` joins into one code point, and a surrogate escape without its pair stays
///   a lone surrogate (`JSONString.codePoints`);
/// - a repeated key keeps its first position and its last value;
/// - a byte-order mark is refused, as `json.loads` refuses one on a `str`.
///
/// Errors carry Python's message and position (in code points), so a message a test or a
/// person compares reads the same.
public enum JSONParser {
    public static func parse(_ bytes: some Collection<UInt8>) throws(JSONReadError) -> JSONValue {
        let cps = try decodeUTF8(Array(bytes))
        return try parse(codePoints: cps)
    }

    public static func parse(_ text: String) throws(JSONReadError) -> JSONValue {
        try parse(codePoints: text.unicodeScalars.map(\.value))
    }

    public static func parse(codePoints: [UInt32]) throws(JSONReadError) -> JSONValue {
        var p = Scanner(s: codePoints)
        if p.s.first == 0xFEFF {
            throw .decode(JSONDecodeError(msg: "Unexpected UTF-8 BOM (decode using utf-8-sig)",
                                          s: codePoints, pos: 0))
        }
        do throws(ScanError) {
            p.skipWS()
            let v = try p.value()
            p.skipWS()
            if p.i != p.s.count { throw .decode(p.fail("Extra data", at: p.i)) }
            return v
        } catch {
            switch error {
            case .decode(let e): throw .decode(e)
            case .tooManyDigits(let n): throw .tooManyDigits(n)
            }
        }
    }

    /// Strict UTF-8, as `bytes.decode("utf-8")`: no overlongs, no surrogates, nothing past
    /// U+10FFFF.
    static func decodeUTF8(_ b: [UInt8]) throws(JSONReadError) -> [UInt32] {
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
                throw .utf8(UTF8DecodeError(bytes: b, start: i, end: i + 1,
                                            reason: "invalid start byte"))
            }
            var cp = UInt32(c0) & (need == 1 ? 0x1F : need == 2 ? 0x0F : 0x07)
            for k in 1...need {
                guard i + k < b.count else {
                    throw .utf8(UTF8DecodeError(bytes: b, start: i, end: b.count,
                                                reason: "unexpected end of data"))
                }
                let cb = b[i + k]
                let ok = k == 1 ? second.contains(cb) : (0x80...0xBF).contains(cb)
                guard ok else {
                    throw .utf8(UTF8DecodeError(bytes: b, start: i, end: i + k,
                                                reason: "invalid continuation byte"))
                }
                cp = (cp << 6) | UInt32(cb & 0x3F)
            }
            out.append(cp)
            i += need + 1
        }
        return out
    }
}

/// `UnicodeDecodeError` from `bytes.decode("utf-8")`, with CPython's message.
public struct UTF8DecodeError: Error, Equatable, CustomStringConvertible {
    public let start: Int
    public let end: Int
    public let reason: String
    let firstByte: UInt8

    init(bytes: [UInt8], start: Int, end: Int, reason: String) {
        self.start = start
        self.end = end
        self.reason = reason
        self.firstByte = bytes[start]
    }

    public var description: String {
        if end - start == 1 {
            let h = String(firstByte, radix: 16)
            return "'utf-8' codec can't decode byte 0x\(firstByte < 16 ? "0" + h : h) in "
                + "position \(start): \(reason)"
        }
        return "'utf-8' codec can't decode bytes in position \(start)-\(end - 1): \(reason)"
    }
}

public enum JSONReadError: Error, Equatable, CustomStringConvertible {
    /// Not UTF-8: Python fails here, reading the file, before `json` sees the text.
    case utf8(UTF8DecodeError)
    case decode(JSONDecodeError)
    /// An integer of more than 4300 digits: a `ValueError` from `int()`, not a
    /// `JSONDecodeError`, so it has no position.
    case tooManyDigits(Int)

    public var description: String {
        switch self {
        case .utf8(let e): return e.description
        case .decode(let e): return e.description
        case .tooManyDigits(let n):
            return "Exceeds the limit (4300 digits) for integer string conversion: value has "
                + "\(n) digits; use sys.set_int_max_str_digits() to increase the limit"
        }
    }
}

enum ScanError: Error {
    case decode(JSONDecodeError)
    case tooManyDigits(Int)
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
    var i = 0

    init(s: [UInt32]) { self.s = s }

    func fail(_ msg: String, at pos: Int) -> JSONDecodeError {
        JSONDecodeError(msg: msg, s: s, pos: pos)
    }

    mutating func skipWS() {
        while i < s.count, s[i] == 0x20 || s[i] == 0x09 || s[i] == 0x0A || s[i] == 0x0D { i += 1 }
    }

    func at(_ k: Int) -> UInt32? { k < s.count ? s[k] : nil }

    func matches(_ word: String, at k: Int) -> Bool {
        let w = Array(word.unicodeScalars.map(\.value))
        guard k + w.count <= s.count else { return false }
        return Array(s[k..<(k + w.count)]) == w
    }

    mutating func value() throws(ScanError) -> JSONValue {
        guard let c = at(i) else { throw .decode(fail("Expecting value", at: i)) }
        switch c {
        case 0x22: // "
            i += 1
            do throws(JSONDecodeError) { return .string(try string(start: i - 1)) } catch { throw .decode(error) }
        case 0x7B: return try object()
        case 0x5B: return try array()
        case 0x6E where matches("null", at: i): i += 4; return .null
        case 0x74 where matches("true", at: i): i += 4; return .bool(true)
        case 0x66 where matches("false", at: i): i += 5; return .bool(false)
        case 0x4E where matches("NaN", at: i): i += 3; return .double(.nan)
        case 0x49 where matches("Infinity", at: i): i += 8; return .double(.infinity)
        case 0x2D where matches("-Infinity", at: i): i += 9; return .double(-.infinity)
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
    mutating func number() throws(ScanError) -> JSONValue? {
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
        let text = String(String.UnicodeScalarView(s[start..<k].map { Unicode.Scalar($0)! }))
        i = k
        if isFloat {
            // Swift's Double(String) rounds correctly, as Python's float() does, and gives
            // infinity for an exponent past the range, as Python does.
            return .double(Double(text)!)
        }
        if let n = Int(text) { return .int(n) }
        let digits = text.hasPrefix("-") ? text.count - 1 : text.count
        if digits > 4300 {
            throw .tooManyDigits(digits)
        }
        return .bigInt(text)
    }

    mutating func hex4(_ k: Int) -> UInt32? {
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
    mutating func string(start: Int) throws(JSONDecodeError) -> JSONString {
        var out: [UInt32] = []
        while true {
            guard let c = at(i) else { throw fail("Unterminated string starting at", at: start) }
            if c == 0x22 { i += 1; break }
            if c < 0x20 { throw fail("Invalid control character at", at: i) }
            if c != 0x5C { out.append(c); i += 1; continue }
            guard let e = at(i + 1) else { throw fail("Unterminated string starting at", at: start) }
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
                guard var u = hex4(i + 2) else { throw fail("Invalid \\uXXXX escape", at: i + 1) }
                i += 6
                if (0xD800...0xDBFF).contains(u), at(i) == 0x5C, at(i + 1) == 0x75 {
                    guard let u2 = hex4(i + 2) else {
                        throw fail("Invalid \\uXXXX escape", at: i + 1)
                    }
                    if (0xDC00...0xDFFF).contains(u2) {
                        u = 0x10000 + ((u - 0xD800) << 10) + (u2 - 0xDC00)
                        i += 6
                    }
                }
                out.append(u)
                continue
            default:
                throw fail("Invalid \\escape", at: i)
            }
            i += 2
        }
        return JSONString.from(codePoints: out)
    }

    mutating func object() throws(ScanError) -> JSONValue {
        let open = i
        i += 1
        var obj = JSONObject()
        skipWS()
        if at(i) == 0x7D { i += 1; return .object(obj) }
        while true {
            guard at(i) == 0x22 else {
                throw .decode(fail("Expecting property name enclosed in double quotes", at: i))
            }
            i += 1
            let key: JSONString
            do throws(JSONDecodeError) { key = try string(start: i - 1) } catch { throw .decode(error) }
            skipWS()
            guard at(i) == 0x3A else { throw .decode(fail("Expecting ':' delimiter", at: i)) }
            i += 1
            skipWS()
            obj[key] = try value()
            skipWS()
            if at(i) == 0x7D { i += 1; return .object(obj) }
            guard at(i) == 0x2C else { throw .decode(fail("Expecting ',' delimiter", at: i)) }
            let comma = i
            i += 1
            skipWS()
            if at(i) == 0x7D { throw .decode(fail("Illegal trailing comma before end of object", at: comma)) }
            if at(i) != 0x22 {
                throw .decode(fail("Expecting property name enclosed in double quotes", at: i))
            }
            _ = open
        }
    }

    mutating func array() throws(ScanError) -> JSONValue {
        i += 1
        var items: [JSONValue] = []
        skipWS()
        if at(i) == 0x5D { i += 1; return .array(items) }
        while true {
            items.append(try value())
            skipWS()
            if at(i) == 0x5D { i += 1; return .array(items) }
            guard at(i) == 0x2C else { throw .decode(fail("Expecting ',' delimiter", at: i)) }
            let comma = i
            i += 1
            skipWS()
            if at(i) == 0x5D { throw .decode(fail("Illegal trailing comma before end of array", at: comma)) }
        }
    }
}
