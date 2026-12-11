#if canImport(SQLite3)
import WanderModel
import WanderReview

// What `photos_app.py` does to a value of the database once Python has it: `str()`, `int()`,
// truth, `==`. Photos writes each column with one storage class, and for those these are
// the obvious conversions; they are written out for the others too, so that a database
// that holds a surprise is read as Python reads it, or refused where Python raises.

/// Python raised where Swift has no value to give: the reading stops.
struct PythonRaised: Error {
    /// The exception Python raises, for the message.
    let type: String
    let message: String
}

extension SQLValue {
    /// `str(v)`
    var pyStr: String {
        switch self {
        case .null: return "None"
        case .integer(let n): return String(n)
        case .real(let x): return PythonFloat.repr(x)
        case .text(let s): return s
        case .blob(let b): return Self.bytesRepr(b)
        }
    }

    /// `bool(v)`
    var truthy: Bool {
        switch self {
        case .null: return false
        case .integer(let n): return n != 0
        case .real(let x): return x != 0
        case .text(let s): return !s.isEmpty
        case .blob(let b): return !b.isEmpty
        }
    }

    /// `v or default`
    func or(_ other: SQLValue) -> SQLValue { truthy ? self : other }

    /// `v in (None, "")`
    var isNoneOrEmpty: Bool {
        switch self {
        case .null: return true
        case .text(let s): return s.isEmpty
        default: return false
        }
    }

    /// `int(v) == 1`, raising where `int(v)` does.
    func intIsOne() throws(PythonRaised) -> Bool {
        switch self {
        case .integer(let n): return n == 1
        case .real(let x):
            guard x.isFinite else {
                throw PythonRaised(type: x.isNaN ? "ValueError" : "OverflowError",
                                   message: x.isNaN ? "cannot convert float NaN to integer"
                                       : "cannot convert float infinity to integer")
            }
            return x.rounded(.towardZero) == 1
        case .text(let s):
            guard let v = Py.intOf(JSONString(s)) else {
                throw PythonRaised(type: "ValueError",
                                   message: "invalid literal for int() with base 10: \(Py.repr(JSONString(s)))")
            }
            return v == .int(1)
        case .blob(let b):
            // `int(b"1")` reads ASCII digits as `int("1")` does.
            guard b.allSatisfy({ $0 < 0x80 }),
                  let v = Py.intOf(JSONString(String(decoding: b, as: UTF8.self))) else {
                throw PythonRaised(type: "ValueError",
                                   message: "invalid literal for int() with base 10: \(Self.bytesRepr(b))")
            }
            return v == .int(1)
        case .null:
            throw PythonRaised(type: "TypeError",
                               message: "int() argument must be a string, a bytes-like object or a real number, not 'NoneType'")
        }
    }

    /// `v == 1`
    var equalsOne: Bool {
        switch self {
        case .integer(let n): return n == 1
        case .real(let x): return x == 1
        default: return false
        }
    }

    /// `int(v) if isinstance(v, (int, float)) else None`
    func zone() throws(PythonRaised) -> Int? {
        switch self {
        case .integer(let n): return Int(n)
        case .real(let x):
            guard x.isFinite else {
                throw PythonRaised(type: x.isNaN ? "ValueError" : "OverflowError",
                                   message: "cannot convert float \(x.isNaN ? "NaN" : "infinity") to integer")
            }
            guard let n = Int(exactly: x.rounded(.towardZero)) else {
                throw PythonRaised(type: "OverflowError", message: "zone \(PythonFloat.repr(x)) is out of range")
            }
            return n
        default: return nil
        }
    }

    /// The number a numeric column holds, as `float(v)`. Every column read this way is a
    /// sum or has passed a `BETWEEN`, which no text or blob does.
    func double() throws(PythonRaised) -> Double {
        switch self {
        case .integer(let n): return Double(n)
        case .real(let x): return x
        default: throw PythonRaised(type: "TypeError", message: "\(pyStr) is not a number")
        }
    }

    /// `repr(bytes)`
    static func bytesRepr(_ b: [UInt8]) -> String {
        let quote: UInt8 = (b.contains(0x27) && !b.contains(0x22)) ? 0x22 : 0x27
        var out = "b" + String(UnicodeScalar(quote))
        for c in b {
            switch c {
            case quote, 0x5C: out += "\\" + String(UnicodeScalar(c))
            case 0x09: out += "\\t"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x20..<0x7F: out += String(UnicodeScalar(c))
            default:
                let hex = String(c, radix: 16)
                out += "\\x" + (hex.count == 1 ? "0" + hex : hex)
            }
        }
        return out + String(UnicodeScalar(quote))
    }
}

/// `origin_of(importer, captured)` on the values as the database holds them, which is how
/// `without_location()` and the query's filter call it: a bundle id that is not text makes
/// Python's `startswith` raise.
enum PythonOrigin {
    static func of(_ importer: SQLValue, captured: SQLValue) throws(PythonRaised) -> Origin {
        switch importer {
        case .null: return captured.equalsOne ? .ownCamera : .unknown
        case .text(let s): return Origin.of(importer: s, captured: captured.equalsOne)
        case .integer, .real:
            throw PythonRaised(type: "AttributeError",
                               message: "'\(importer.pyTypeName)' object has no attribute 'startswith'")
        case .blob:
            throw PythonRaised(type: "TypeError", message: "startswith first arg must be bytes or a tuple of bytes, not str")
        }
    }
}

extension SQLValue {
    var pyTypeName: String {
        switch self {
        case .null: return "NoneType"
        case .integer: return "int"
        case .real: return "float"
        case .text: return "str"
        case .blob: return "bytes"
        }
    }
}
#endif
