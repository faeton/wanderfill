/// What Python does with a JSON value: equality, ordering, truth, `repr` and `str`.
///
/// The plan's key, its basis and `validate`'s messages are all made by Python operating on
/// whatever a plan file holds, which may be any JSON value in any field. To give the same
/// key, the same order and the same words, Swift has to do what Python does with each of
/// them, errors included: `'<' not supported between instances of 'int' and 'NoneType'`
/// is part of a message `validate` prints.

/// An exception Python would raise, as its type name and `str()`.
public struct PyError: Error, Equatable, CustomStringConvertible {
    public let type: String
    public let message: String

    public init(_ type: String, _ message: String) {
        self.type = type
        self.message = message
    }

    /// `f"{type(exc).__name__}: {exc}"`
    public var description: String { "\(type): \(message)" }
}

public enum Py {
    /// `type(v).__name__`
    public static func typeName(_ v: JSONValue) -> String {
        switch v {
        case .null: return "NoneType"
        case .bool: return "bool"
        case .int, .bigInt: return "int"
        case .double: return "float"
        case .string: return "str"
        case .array: return "list"
        case .object: return "dict"
        }
    }

    // -- numbers --------------------------------------------------------------------------

    enum Num {
        case int(Int)
        case big(negative: Bool, digits: String)  // digits without sign or leading zeros
        case double(Double)
    }

    static func num(_ v: JSONValue) -> Num? {
        switch v {
        case .bool(let b): return .int(b ? 1 : 0)
        case .int(let n): return .int(n)
        case .bigInt(let s):
            let neg = s.hasPrefix("-")
            return .big(negative: neg, digits: neg ? String(s.dropFirst()) : s)
        case .double(let d): return .double(d)
        default: return nil
        }
    }

    /// -1, 0, 1, or nil when either is NaN (every comparison with NaN is false).
    static func compare(_ a: Num, _ b: Num) -> Int? {
        switch (a, b) {
        case let (.int(x), .int(y)): return x < y ? -1 : (x > y ? 1 : 0)
        case let (.double(x), .double(y)):
            if x.isNaN || y.isNaN { return nil }
            return x < y ? -1 : (x > y ? 1 : 0)
        case let (.int(x), .double(y)): return compareIntDouble(x, y)
        case let (.double(x), .int(y)): return compareIntDouble(y, x).map { -$0 }
        case let (.big(n1, d1), .big(n2, d2)):
            if n1 != n2 { return n1 ? -1 : 1 }
            let mag = d1.count != d2.count ? (d1.count < d2.count ? -1 : 1)
                : (d1 == d2 ? 0 : (d1 < d2 ? -1 : 1))  // same length: ASCII digits order
            return n1 ? -mag : mag
        case let (.big(neg, _), .int):
            return neg ? -1 : 1  // a big int is outside Int's range
        case let (.int, .big(neg, _)):
            return neg ? 1 : -1
        case let (.big(neg, digits), .double(y)):
            if y.isNaN { return nil }
            let x = Double((neg ? "-" : "") + digits) ?? (neg ? -.infinity : .infinity)
            return x < y ? -1 : (x > y ? 1 : (neg ? -1 : 1))
        case (.double, .big):
            return compare(b, a).map { -$0 }
        }
    }

    /// Python compares an int and a float exactly, not by rounding the int.
    static func compareIntDouble(_ x: Int, _ y: Double) -> Int? {
        if y.isNaN { return nil }
        if y >= 9223372036854775808.0 { return -1 }
        if y < -9223372036854775808.0 { return 1 }
        let f = y.rounded(.down)
        let fi = Int(f)
        if x < fi { return -1 }
        if x > fi { return 1 }
        return f == y ? 0 : -1  // x == floor(y) < y
    }

    // -- equality and order ----------------------------------------------------------------

    /// `a == b`. Never raises for JSON values.
    public static func eq(_ a: JSONValue, _ b: JSONValue) -> Bool {
        if let x = num(a), let y = num(b) { return compare(x, y) == 0 }
        switch (a, b) {
        case (.null, .null): return true
        case let (.string(x), .string(y)): return x == y
        case let (.array(x), .array(y)):
            return x.count == y.count && zip(x, y).allSatisfy { eq($0, $1) }
        case let (.object(x), .object(y)):
            guard x.count == y.count else { return false }
            for e in x.entries {
                guard let other = y[e.key], eq(e.value, other) else { return false }
            }
            return true
        default: return false
        }
    }

    static func unorderable(_ a: JSONValue, _ b: JSONValue) -> PyError {
        PyError("TypeError", "'<' not supported between instances of '\(typeName(a))' and "
                + "'\(typeName(b))'")
    }

    /// `a < b`, or the `TypeError` Python raises.
    public static func lt(_ a: JSONValue, _ b: JSONValue) throws(PyError) -> Bool {
        if let x = num(a), let y = num(b) { return compare(x, y) == -1 }
        switch (a, b) {
        case let (.string(x), .string(y)): return JSONString.pythonLess(x, y)
        case let (.array(x), .array(y)): return try seqLess(x, y)
        default: throw unorderable(a, b)
        }
    }

    /// A list or tuple `<`: the first pair that is not equal decides, else the length.
    public static func seqLess(_ x: [JSONValue], _ y: [JSONValue]) throws(PyError) -> Bool {
        for (a, b) in zip(x, y) where !eq(a, b) {
            return try lt(a, b)
        }
        return x.count < y.count
    }

    /// `bool(v)`
    public static func truthy(_ v: JSONValue) -> Bool {
        switch v {
        case .null: return false
        case .bool(let b): return b
        case .int(let n): return n != 0
        case .bigInt: return true
        case .double(let d): return d != 0
        case .string(let s): return !s.codePointArray.isEmpty
        case .array(let a): return !a.isEmpty
        case .object(let o): return o.count > 0
        }
    }

    // -- repr and str ----------------------------------------------------------------------

    /// `repr(v)`
    public static func repr(_ v: JSONValue) -> String {
        switch v {
        case .null: return "None"
        case .bool(let b): return b ? "True" : "False"
        case .int(let n): return String(n)
        case .bigInt(let s): return s
        case .double(let d): return PythonFloat.repr(d)
        case .string(let s): return repr(s)
        case .array(let a): return "[" + a.map(repr).joined(separator: ", ") + "]"
        case .object(let o):
            return "{" + o.entries.map { repr($0.key) + ": " + repr($0.value) }
                .joined(separator: ", ") + "}"
        }
    }

    /// `str(v)`: the text itself for a string, `repr` for anything else.
    public static func str(_ v: JSONValue) -> String {
        if case .string(let s) = v { return text(s) }
        return repr(v)
    }

    /// A string as Swift text. A lone surrogate cannot be one; it is shown as Python's
    /// `repr` shows it, which is where it would end up in a message anyway.
    public static func text(_ s: JSONString) -> String {
        switch s {
        case .text(let t): return t
        case .codePoints(let cps):
            return cps.map { cp in
                Unicode.Scalar(cp).map { String($0) } ?? "\\u" + hex4(cp)
            }.joined()
        }
    }

    /// `repr(str)`: CPython's `unicode_repr`.
    public static func repr(_ s: JSONString) -> String {
        let cps = s.codePointArray
        let hasSingle = cps.contains(0x27), hasDouble = cps.contains(0x22)
        let quote: UInt32 = hasSingle && !hasDouble ? 0x22 : 0x27
        var out = String(Unicode.Scalar(quote)!)
        for cp in cps {
            switch cp {
            case quote, 0x5C: out += "\\" + String(Unicode.Scalar(cp)!)
            case 0x09: out += "\\t"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0..<0x20, 0x7F: out += "\\x" + hex(cp, 2)
            case 0x20..<0x7F: out.unicodeScalars.append(Unicode.Scalar(cp)!)
            default:
                if let sc = Unicode.Scalar(cp), isPrintable(sc) {
                    out.unicodeScalars.append(sc)
                } else if cp <= 0xFF {
                    out += "\\x" + hex(cp, 2)
                } else if cp <= 0xFFFF {
                    out += "\\u" + hex(cp, 4)
                } else {
                    out += "\\U" + hex(cp, 8)
                }
            }
        }
        out.unicodeScalars.append(Unicode.Scalar(quote)!)
        return out
    }

    static func hex(_ v: UInt32, _ width: Int) -> String {
        let h = String(v, radix: 16)
        return String(repeating: "0", count: max(0, width - h.count)) + h
    }

    /// `str.isprintable` for one character: not a control, format, surrogate, private-use,
    /// unassigned or separator character, the space excepted. Swift's Unicode tables may be
    /// a version ahead of Python 3.13's (15.1): a character assigned since then is printable
    /// here and escaped there.
    static func isPrintable(_ sc: Unicode.Scalar) -> Bool {
        if sc.value == 0x20 { return true }
        switch sc.properties.generalCategory {
        case .control, .format, .surrogate, .privateUse, .unassigned,
             .lineSeparator, .paragraphSeparator, .spaceSeparator:
            return false
        default:
            return true
        }
    }

    /// `model._r`: `repr` that cannot fill a screen.
    public static func r(_ v: JSONValue) -> String {
        let text = repr(v)
        let scalars = Array(text.unicodeScalars)
        if scalars.count <= 60 { return text }
        var s = String.UnicodeScalarView()
        s.append(contentsOf: scalars.prefix(57))
        return String(s) + "..."
    }
}
