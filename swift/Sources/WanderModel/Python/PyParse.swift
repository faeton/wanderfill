#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// What Python does with text it is asked to read as a number, and the few formats a
/// message or a list writes numbers in: `int(str)`, `float(str)`, `round(x, n)`,
/// `f"{x:.2f}"` and `f"{x:g}"`.
extension Py {
    /// `str.isspace` for one character (Python 3.13): bidirectional class WS, B or S, or
    /// general category Zs.
    public static func isSpace(_ cp: UInt32) -> Bool {
        switch cp {
        case 0x09...0x0D, 0x1C...0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029,
             0x202F, 0x205F, 0x3000:
            return true
        default:
            return false
        }
    }

    /// `str.isprintable` for one code point; a lone surrogate is not.
    public static func isPrintable(_ cp: UInt32) -> Bool {
        guard let sc = Unicode.Scalar(cp) else { return false }
        return isPrintable(sc)
    }

    /// `str.strip()`: Python's whitespace off both ends.
    public static func strip(_ cps: [UInt32]) -> ArraySlice<UInt32> {
        var s = cps[...]
        while let f = s.first, isSpace(f) { s = s.dropFirst() }
        while let l = s.last, isSpace(l) { s = s.dropLast() }
        return s
    }

    /// `_PyUnicode_TransformDecimalAndSpaceToASCII`, then the ASCII whitespace off both
    /// ends, as `int()` and `float()` of a `str` begin.
    static func numeral(_ s: JSONString) -> [UInt8] {
        var out: [UInt8] = []
        for cp in s.codePointArray {
            if cp < 127 {
                out.append(UInt8(cp))
            } else if isSpace(cp) {
                out.append(0x20)
            } else if let sc = Unicode.Scalar(cp), sc.properties.numericType == .decimal,
                      let v = sc.properties.numericValue, v >= 0, v <= 9 {
                out.append(0x30 + UInt8(v))
            } else {
                out.append(0x3F)  // '?', which nothing reads as a number
            }
        }
        let ascii: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D]
        while let f = out.first, ascii.contains(f) { out.removeFirst() }
        while let l = out.last, ascii.contains(l) { out.removeLast() }
        return out
    }

    static func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }

    /// Underscores out, where each stands between two digits; nil where one does not.
    static func withoutUnderscores(_ b: [UInt8]) -> [UInt8]? {
        var out: [UInt8] = []
        for (i, c) in b.enumerated() {
            if c == 0x5F {
                guard i > 0, i + 1 < b.count, isDigit(b[i - 1]), isDigit(b[i + 1]) else {
                    return nil
                }
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// `int(s)` of a `str`, base 10: the number as JSON holds it, or nil where Python
    /// raises `ValueError`.
    public static func intOf(_ s: JSONString) -> JSONValue? {
        var b = numeral(s)
        var negative = false
        if let f = b.first, f == 0x2B || f == 0x2D {
            negative = f == 0x2D
            b.removeFirst()
        }
        guard let f = b.first, isDigit(f), let digits = withoutUnderscores(b),
              digits.allSatisfy(isDigit), digits.count <= 4300 else { return nil }
        var text = String(decoding: digits.drop { $0 == 0x30 }, as: UTF8.self)
        if text.isEmpty { return .int(0) }
        if negative { text = "-" + text }
        return Int(text).map(JSONValue.int) ?? .bigInt(text)
    }

    /// `float(s)` of a `str`, or nil where Python raises `ValueError`. Python's own
    /// grammar: no hexadecimal, `inf`, `infinity` and `nan` in any case.
    public static func floatOf(_ s: JSONString) -> Double? {
        var b = numeral(s)
        var sign = 1.0
        var body = b[...]
        if let f = body.first, f == 0x2B || f == 0x2D {
            sign = f == 0x2D ? -1 : 1
            body = body.dropFirst()
        }
        let word = String(decoding: body, as: UTF8.self).lowercased()
        if word == "inf" || word == "infinity" { return sign * .infinity }
        if word == "nan" { return .nan }
        guard let clean = withoutUnderscores(b) else { return nil }
        b = clean
        // [sign] (digits [. digits?] | . digits) [(e|E) [sign] digits]
        var i = 0
        if i < b.count, b[i] == 0x2B || b[i] == 0x2D { i += 1 }
        var mantissa = 0
        while i < b.count, isDigit(b[i]) { i += 1; mantissa += 1 }
        if i < b.count, b[i] == 0x2E {
            i += 1
            while i < b.count, isDigit(b[i]) { i += 1; mantissa += 1 }
        }
        guard mantissa > 0 else { return nil }
        if i < b.count, b[i] == 0x65 || b[i] == 0x45 {
            i += 1
            if i < b.count, b[i] == 0x2B || b[i] == 0x2D { i += 1 }
            var exponent = 0
            while i < b.count, isDigit(b[i]) { i += 1; exponent += 1 }
            guard exponent > 0 else { return nil }
        }
        guard i == b.count else { return nil }
        return Double(String(decoding: b, as: UTF8.self))
    }

    /// C's `snprintf(format, x)`, correctly rounded as CPython's float formatting is.
    static func printf(_ format: String, _ x: Double) -> String {
        var buffer = [CChar](repeating: 0, count: 512)
        _ = withVaList([x]) { args in
            buffer.withUnsafeMutableBufferPointer { vsnprintf($0.baseAddress, 512, format, args) }
        }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                      as: UTF8.self)
    }

    /// `round(x, ndigits)` of a float, for the few digits a list keeps: the correctly
    /// rounded decimal, a half going to the even one, read back.
    public static func round(_ x: Double, _ ndigits: Int) -> Double {
        guard x.isFinite, x != 0 else { return x }
        return Double(printf("%.\(ndigits)f", x)) ?? x
    }

    /// `f"{x:.{n}f}"`
    public static func fixed(_ x: Double, _ digits: Int) -> String {
        printf("%.\(digits)f", x)
    }

    /// `f"{x:g}"`
    public static func g(_ x: Double) -> String { printf("%g", x) }
}
