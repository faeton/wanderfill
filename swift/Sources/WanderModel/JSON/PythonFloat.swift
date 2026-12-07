/// `repr(float)` as CPython writes it.
///
/// Both languages print the shortest digit string that reads back as the same double, and
/// of those the closest to it. They differ only in layout: Python writes fixed notation
/// while the decimal point is within 16 places (`1000000000000000.0`, `0.0001`), and
/// exponent notation outside that with a signed exponent of at least two digits (`1e+16`,
/// `1e-05`), where Swift switches at other points (`1e+15`). So the digits come from
/// Swift's `description` and the layout is Python's `format_float_short` with mode `r`.
public enum PythonFloat {
    public static func repr(_ x: Double) -> String {
        if x.isNaN { return "nan" }
        if x.isInfinite { return x > 0 ? "inf" : "-inf" }
        let neg = x.sign == .minus
        let (digits, decpt) = shortest(abs(x))
        var s = neg ? "-" : ""
        if digits == "0" {
            return s + "0.0"
        }
        let n = digits.count
        if decpt > -4 && decpt <= 16 {
            if decpt <= 0 {
                s += "0." + String(repeating: "0", count: -decpt) + digits
            } else if decpt >= n {
                s += digits + String(repeating: "0", count: decpt - n) + ".0"
            } else {
                let cut = digits.index(digits.startIndex, offsetBy: decpt)
                s += digits[..<cut] + "." + digits[cut...]
            }
        } else {
            let e = decpt - 1
            s += String(digits.first!)
            if n > 1 { s += "." + digits.dropFirst() }
            let ae = abs(e)
            s += (e < 0 ? "e-" : "e+") + (ae < 10 ? "0" : "") + String(ae)
        }
        return s
    }

    /// The shortest round-trip digits of a finite non-negative double, with no leading or
    /// trailing zeros, and `decpt` such that the value is `0.<digits> × 10^decpt`.
    static func shortest(_ x: Double) -> (String, Int) {
        if x == 0 { return ("0", 1) }
        let desc = x.description  // "1.0", "0.001", "1e-05", "1.2345e+20"
        var mantissa = Substring(desc)
        var exp = 0
        if let e = desc.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = desc[..<e]
            exp = Int(desc[desc.index(after: e)...])!
        }
        var intPart = mantissa
        var frac: Substring = ""
        if let dot = mantissa.firstIndex(of: ".") {
            intPart = mantissa[..<dot]
            frac = mantissa[mantissa.index(after: dot)...]
        }
        var all = Array(intPart + frac)
        var decpt = intPart.count + exp
        while all.first == "0" {
            all.removeFirst()
            decpt -= 1
        }
        while all.last == "0" { all.removeLast() }
        return (String(all), decpt)
    }
}
