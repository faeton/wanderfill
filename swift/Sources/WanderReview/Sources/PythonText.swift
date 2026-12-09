// What Python does with text on its way to a number or a day: `str.strip`, the digits
// of every script, and `float(str)`. A track file is read by these rules in Python
// (`sources/files.py`), so a row that Python reads has to be read here, and one it
// refuses refused: `skipped` is counted from the difference.
//
// Text is held as code points, as a Python `str` holds it, and never as `Character`s: a
// comma followed by a combining accent is still a comma to `csv`, and one `Character`
// to Swift.

enum PyText {
    /// `str.isspace()` of one character: Unicode's white space and the four information
    /// separators (U+001C to U+001F) that Python adds to it. Written out as Python 3.13
    /// has it (Unicode 15.1), so that it does not move with the tables of the platform.
    static func isSpace(_ c: UInt32) -> Bool {
        switch c {
        case 0x09...0x0D, 0x1C...0x1F, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029,
             0x202F, 0x205F, 0x3000:
            return true
        default:
            return false
        }
    }

    /// `str.strip()`
    static func strip(_ s: some BidirectionalCollection<UInt32>) -> [UInt32] {
        guard let first = s.firstIndex(where: { !isSpace($0) }),
              let last = s.lastIndex(where: { !isSpace($0) }) else { return [] }
        return Array(s[first...last])
    }

    /// The zero of every run of decimal digits in Unicode 15.1, which is what Python 3.13
    /// knows: 68 scripts, each with its ten digits in a row. Unicode promises that a new
    /// script's digits are such a row too, and adds some with most versions, so the
    /// platform's own table would read digits that Python does not yet.
    static let zeros: [UInt32] = [
        0x30, 0x660, 0x6F0, 0x7C0, 0x966, 0x9E6, 0xA66, 0xAE6, 0xB66, 0xBE6, 0xC66, 0xCE6, 0xD66,
        0xDE6, 0xE50, 0xED0, 0xF20, 0x1040, 0x1090, 0x17E0, 0x1810, 0x1946, 0x19D0, 0x1A80, 0x1A90,
        0x1B50, 0x1BB0, 0x1C40, 0x1C50, 0xA620, 0xA8D0, 0xA900, 0xA9D0, 0xA9F0, 0xAA50, 0xABF0,
        0xFF10, 0x104A0, 0x10D30, 0x11066, 0x110F0, 0x11136, 0x111D0, 0x112F0, 0x11450, 0x114D0,
        0x11650, 0x116C0, 0x11730, 0x118E0, 0x11950, 0x11C50, 0x11D50, 0x11DA0, 0x11F50, 0x16A60,
        0x16AC0, 0x16B50, 0x1D7CE, 0x1D7D8, 0x1D7E2, 0x1D7EC, 0x1D7F6, 0x1E140, 0x1E2F0, 0x1E4F0,
        0x1E950, 0x1FBF0,
    ]

    /// `Py_UNICODE_TODECIMAL`: the value of a decimal digit of any script, which is what
    /// `\d` matches in a pattern and what `int()` and `float()` read. `nil` for anything
    /// else, a superscript two and a Roman numeral included.
    static func decimal(_ c: UInt32) -> Int? {
        if c < 0x80 { return c >= 0x30 && c <= 0x39 ? Int(c - 0x30) : nil }
        var lo = 0, hi = zeros.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if zeros[mid] <= c { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, c - zeros[lo - 1] < 10 else { return nil }
        return Int(c - zeros[lo - 1])
    }

    /// `int(text)` of what a pattern of `strptime` matched: digits of any script, after
    /// a space at most.
    static func int(_ s: some Sequence<UInt32>) -> Int {
        s.reduce(0) { n, c in decimal(c).map { n * 10 + $0 } ?? n }
    }

    /// `float(text)`, or `nil` where Python raises `ValueError` (CPython 3.13.5:
    /// `PyFloat_FromString`, `_Py_string_to_number_with_underscores` and
    /// `float_from_string_inner`).
    ///
    /// It reads more than a decimal number: white space around it, an underscore between
    /// two digits, digits of any script, `nan`, `inf` and `infinity` in any case with a
    /// sign, and an exponent. A number too large is infinite and one too small is zero,
    /// and neither is an error. It refuses a hexadecimal number, a decimal comma, and a
    /// NUL anywhere.
    static func float(_ text: some Collection<UInt32>) -> Double? {
        // `_PyUnicode_TransformDecimalAndSpaceToASCII`. Text that is all ASCII is taken as
        // it is. In any other, a space of any kind is a space and a digit of any script
        // its ASCII digit, and the first character that is neither ends it with a `?`,
        // which is no part of a number.
        var b: [UInt8] = []
        b.reserveCapacity(text.count)
        if text.allSatisfy({ $0 < 0x80 }) {
            b = text.map { UInt8($0) }
        } else {
            for c in text {
                if c < 127 {
                    b.append(UInt8(c))
                } else if isSpace(c) {
                    b.append(0x20)
                } else if let d = decimal(c) {
                    b.append(0x30 + UInt8(d))
                } else {
                    b.append(0x3F)
                    break
                }
            }
        }
        // A C string ends at its first NUL, and what is cut there is never the whole.
        if b.contains(0) { return nil }
        if b.contains(0x5F) {
            var kept: [UInt8] = []
            var prev: UInt8 = 0
            for c in b {
                if c == 0x5F {
                    if !isDigit(prev) { return nil }  // only after a digit
                } else {
                    if prev == 0x5F, !isDigit(c) { return nil }  // and only before one
                    kept.append(c)
                }
                prev = c
            }
            if prev == 0x5F { return nil }
            b = kept
        }
        // `Py_ISSPACE`: the six of C, not the spaces of `str.isspace`.
        func space(_ c: UInt8) -> Bool { c == 0x20 || (c >= 0x09 && c <= 0x0D) }
        var s = b[...]
        while let c = s.first, space(c) { s = s.dropFirst() }
        if s.isEmpty { return nil }
        while s.count > 1, let c = s.last, space(c) { s = s.dropLast() }
        return number(Array(s))
    }

    static func isDigit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }

    /// `_PyOS_ascii_strtod` on text that has to be a number from end to end: a sign,
    /// digits with a point somewhere among them or at either end, and an exponent; or
    /// `inf`, `infinity` or `nan` (`_Py_parse_inf_or_nan`). The value is the nearest
    /// double, which both C libraries and Swift's own reader give.
    static func number(_ s: [UInt8]) -> Double? {
        let n = s.count
        func at(_ k: Int) -> UInt8 { k < n ? s[k] : 0 }
        var i = 0
        let negative = at(0) == 0x2D
        if negative || at(0) == 0x2B { i = 1 }
        let start = i
        while isDigit(at(i)) { i += 1 }
        let whole = s[start..<i]
        var fraction = s[i..<i]
        if at(i) == 0x2E {
            i += 1
            let from = i
            while isDigit(at(i)) { i += 1 }
            fraction = s[from..<i]
        }
        if whole.isEmpty, fraction.isEmpty {
            let word = String(decoding: s[start...], as: UTF8.self).lowercased()
            if word == "inf" || word == "infinity" { return negative ? -.infinity : .infinity }
            if word == "nan" { return negative ? -.nan : .nan }
            return nil
        }
        var exponent = s[i..<i]
        if at(i) == 0x65 || at(i) == 0x45 {
            var j = i + 1
            if at(j) == 0x2B || at(j) == 0x2D { j += 1 }
            // With no digit after it the `e` is not part of the number, and is left over.
            guard isDigit(at(j)) else { return nil }
            while isDigit(at(j)) { j += 1 }
            exponent = s[(i + 1)..<j]
            i = j
        }
        guard i == n else { return nil }
        // Written out again in the one form every reader of decimals takes: Python reads
        // `5.` and `.5`, and not every reader does.
        var text = negative ? "-" : ""
        text += whole.isEmpty ? "0" : String(decoding: whole, as: UTF8.self)
        if !fraction.isEmpty { text += "." + String(decoding: fraction, as: UTF8.self) }
        if !exponent.isEmpty { text += "e" + String(decoding: exponent, as: UTF8.self) }
        return Double(text)
    }
}
