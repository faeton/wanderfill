#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A civil date, never a `Date` (docs/swift-rebuild.md, section 5.3), with Python's
/// `datetime.date` arithmetic: the proleptic Gregorian calendar, 1 January of year 1 is
/// ordinal 1.
public struct Day: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(_ year: Int, _ month: Int, _ day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public static func < (a: Day, b: Day) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// `date.isoformat()`
    public var description: String {
        func p(_ n: Int, _ w: Int) -> String {
            let s = String(n)
            return String(repeating: "0", count: max(0, w - s.count)) + s
        }
        return "\(p(year, 4))-\(p(month, 2))-\(p(day, 2))"
    }

    static func isLeap(_ y: Int) -> Bool { y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) }

    static func daysInMonth(_ y: Int, _ m: Int) -> Int {
        [31, isLeap(y) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
    }

    static func daysBeforeYear(_ y: Int) -> Int {
        let y1 = y - 1
        return y1 * 365 + y1 / 4 - y1 / 100 + y1 / 400
    }

    static func daysBeforeMonth(_ y: Int, _ m: Int) -> Int {
        var n = 0
        for k in stride(from: 1, to: m, by: 1) { n += daysInMonth(y, k) }
        return n
    }

    /// `ymd_to_ord`
    static func ordinal(_ y: Int, _ m: Int, _ d: Int) -> Int {
        daysBeforeYear(y) + daysBeforeMonth(y, m) + d
    }

    /// `ord_to_ymd`, for any ordinal (C's division truncates; ordinals here are >= 1, and
    /// below that the year comes out as 0 or less, which `check_date_args` then refuses).
    static func fromOrdinal(_ ordinal: Int) -> (Int, Int, Int) {
        let di400y = 146097, di100y = 36524, di4y = 1461
        var n = ordinal - 1
        let n400 = n / di400y
        n = n % di400y
        var year = n400 * 400 + 1
        let n100 = n / di100y
        n = n % di100y
        let n4 = n / di4y
        n = n % di4y
        let n1 = n / 365
        n = n % 365
        year += n100 * 100 + n4 * 4 + n1
        if n1 == 4 || n100 == 4 { return (year - 1, 12, 31) }
        var month = 1
        while n >= daysInMonth(year, month) {
            n -= daysInMonth(year, month)
            month += 1
        }
        return (year, month, n + 1)
    }

    /// Days since 1970-01-01.
    static func fromEpochDays(_ days: Int) -> Day {
        let (y, m, d) = fromOrdinal(days + 719163)
        return Day(y, m, d)
    }

    /// `check_date_args`, then the date: `datetime.date(year, month, day)` once the
    /// arguments are C ints.
    package static func checked(_ y: Int, _ m: Int, _ d: Int) throws(PyError) -> Day {
        if y < 1 || y > 9999 { throw PyError("ValueError", "year \(y) is out of range") }
        if m < 1 || m > 12 { throw PyError("ValueError", "month must be in 1..12") }
        if d < 1 || d > daysInMonth(y, m) {
            throw PyError("ValueError", "day is out of range for month")
        }
        return Day(y, m, d)
    }

    /// `datetime.date.fromisoformat(text)` of CPython 3.13.5 (`date_fromisoformat` in
    /// `Modules/_datetimemodule.c`).
    public static func fromisoformat(_ text: JSONString) throws(PyError) -> Day {
        let invalid = PyError("ValueError", "Invalid isoformat string: \(Py.repr(text))")
        guard case .text(let t) = text else { throw invalid }  // no UTF-8 for a surrogate
        let b = Array(t.utf8)
        guard b.count == 7 || b.count == 8 || b.count == 10,
              let (y, m, d) = isoDate(b, length: b.count) else { throw invalid }
        return try checked(y, m, d)
    }

    /// `parse_isoformat_date(dtstr, len)` of the same file: the year, month and day that
    /// the text gives, `YYYY-MM-DD`, `YYYYMMDD` or a week date, not yet checked to be a
    /// date. `nil` where CPython returns a code that is not 0. `length` is where the date
    /// ends, which only a week date asks: with nothing after the week it is the Monday.
    package static func isoDate(_ b: [UInt8], length: Int) -> (year: Int, month: Int, day: Int)? {
        // A C string: past the end is the terminating NUL, which is not a digit.
        func byte(_ k: Int) -> UInt8 { k < b.count ? b[k] : 0 }
        var p = 0
        func digits(_ n: Int) -> Int? {
            var v = 0
            for _ in 0..<n {
                let c = byte(p)
                p += 1
                guard c >= 0x30, c <= 0x39 else { return nil }
                v = v * 10 + Int(c - 0x30)
            }
            return v
        }
        guard let year = digits(4) else { return nil }
        let sep = byte(p) == 0x2D
        if sep { p += 1 }
        if byte(p) == 0x57 {  // W: an ISO week date
            p += 1
            guard let week = digits(2) else { return nil }
            var weekday = 1
            if p < length {
                if sep {
                    let c = byte(p)
                    p += 1
                    if c != 0x2D { return nil }
                }
                guard let d = digits(1) else { return nil }
                weekday = d
            }
            guard (1...9999).contains(year) else { return nil }
            if week <= 0 || week >= 53 {
                var ok = false
                if week == 53 {
                    let first = (ordinal(year, 1, 1) + 6) % 7
                    ok = first == 3 || (first == 2 && isLeap(year))
                }
                if !ok { return nil }
            }
            if weekday <= 0 || weekday >= 8 { return nil }
            let first = ordinal(year, 1, 1)
            let firstWeekday = (first + 6) % 7
            var monday = first - firstWeekday
            if firstWeekday > 3 { monday += 7 }
            return fromOrdinal(monday + (week - 1) * 7 + weekday - 1)
        }
        guard let month = digits(2) else { return nil }
        if sep {
            let c = byte(p)
            p += 1
            if c != 0x2D { return nil }
        }
        guard let day = digits(2) else { return nil }
        return (year, month, day)
    }
}

func timeOfDayUTC() -> (seconds: Int, micro: Int) {
    var ts = timespec()
    clock_gettime(CLOCK_REALTIME, &ts)
    return (Int(ts.tv_sec), Int(ts.tv_nsec) / 1000)
}

extension Day {
    /// Days since 1 January 1970, for arithmetic on saved times.
    package var daysSinceEpoch: Int { Day.ordinal(year, month, day) - Day.ordinal(1970, 1, 1) }

    package static func fromDaysSinceEpoch(_ days: Int) -> Day { fromEpochDays(days) }
}
