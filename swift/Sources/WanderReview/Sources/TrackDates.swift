import WanderModel

// The day a track file gives for a row, a fix or a feature (`_as_date` in
// `sources/files.py`).
//
// Python tries four spellings with `datetime.strptime` and then
// `datetime.fromisoformat`, and what those two read is wider and odder than "an ISO
// date": a month of one digit, a year in Arabic-Indic digits, a week date, any one
// character between the day and the clock. All of it is ported, from CPython 3.13.5,
// because a day that Python reads and Swift does not is a row counted in `skipped` on
// one side only. What `fromisoformat` reads has changed between Python versions (3.10
// reads only what `isoformat()` writes, 3.14 takes hour 24); 3.13 is the one the
// fixtures are recorded with.

extension TrackFiles {
    /// `_as_date`: the day, or `nil` for text that is not one. Never an error.
    ///
    /// Each of the four spellings is tried on the first characters only, as many as the
    /// spelling is long and two more, so that what follows a day is not read at all:
    /// `2024-05-01T99:99:99` is the first of May. Only text that is none of the four in
    /// its first characters reaches the ISO reader, with every `Z` made `+00:00` first.
    static func asDate(_ value: [UInt32]?) -> Day? {
        let text = PyText.strip(value ?? [])
        if text.isEmpty { return nil }
        for spelling in Strptime.spellings {
            if let day = spelling.day(Array(text.prefix(spelling.length + 2))) { return day }
        }
        var iso: [UInt32] = []
        iso.reserveCapacity(text.count + 5)
        for c in text {
            if c == 0x5A { iso.append(contentsOf: [0x2B, 0x30, 0x30, 0x3A, 0x30, 0x30]) } else { iso.append(c) }
        }
        return ISODateTime.day(iso)
    }

    static func asDate(_ value: String?) -> Day? {
        asDate(value.map { $0.unicodeScalars.map(\.value) })
    }

    static func asDate(_ value: JSONString) -> Day? { asDate(value.codePointArray) }
}

/// `datetime.strptime(text, format).date()` for the four formats `_as_date` uses, as
/// `_strptime.py` of CPython 3.13 matches them: the format made a regular expression,
/// matched from the start with `re.IGNORECASE`, and nothing left over.
struct Strptime {
    /// One character of the pattern.
    enum Atom {
        case char(UInt32)
        /// `[a-b]` of ASCII digits.
        case ascii(ClosedRange<UInt32>)
        /// `\d`: a decimal digit of any script.
        case digit
        /// The `T` of the fourth format, which `IGNORECASE` lets be `t`. No other
        /// character in these patterns has a second case.
        case t

        func matches(_ c: UInt32) -> Bool {
            switch self {
            case .char(let want): return c == want
            case .ascii(let range): return range.contains(c)
            case .digit: return PyText.decimal(c) != nil
            case .t: return c == 0x54 || c == 0x74
            }
        }
    }

    enum Field: Int { case year, month, day, hour, minute, second }

    enum Piece {
        case literal(Atom)
        /// A directive: its alternatives in the order the pattern lists them. The first
        /// that lets the rest of the pattern match is taken, as a regular expression does.
        case field(Field, [[Atom]])
    }

    let pieces: [Piece]
    /// `len(format)`: the format's own length, `%Y` counting for two.
    let length: Int

    static func r(_ a: Character, _ b: Character) -> Atom {
        .ascii(a.unicodeScalars.first!.value...b.unicodeScalars.first!.value)
    }

    static func c(_ a: Character) -> Atom { .char(a.unicodeScalars.first!.value) }

    // The directives, from `TimeRE.__init__`:
    //   %Y (?P<Y>\d\d\d\d)                          %H (?P<H>2[0-3]|[0-1]\d|\d)
    //   %m (?P<m>1[0-2]|0[1-9]|[1-9])               %M (?P<M>[0-5]\d|\d)
    //   %d (?P<d>3[0-1]|[1-2]\d|0[1-9]|[1-9]| [1-9])  %S (?P<S>6[0-1]|[0-5]\d|\d)
    static let year = Piece.field(.year, [[.digit, .digit, .digit, .digit]])
    static let month = Piece.field(.month, [[c("1"), r("0", "2")], [c("0"), r("1", "9")], [r("1", "9")]])
    static let dayOfMonth = Piece.field(.day, [[c("3"), r("0", "1")], [r("1", "2"), .digit],
                                               [c("0"), r("1", "9")], [r("1", "9")],
                                               [c(" "), r("1", "9")]])
    static let hour = Piece.field(.hour, [[c("2"), r("0", "3")], [r("0", "1"), .digit], [.digit]])
    static let minute = Piece.field(.minute, [[r("0", "5"), .digit], [.digit]])
    static let second = Piece.field(.second, [[c("6"), r("0", "1")], [r("0", "5"), .digit], [.digit]])

    static func lit(_ a: Character) -> Piece { .literal(c(a)) }

    /// `"%Y-%m-%d"`, `"%Y/%m/%d"`, `"%d.%m.%Y"`, `"%Y-%m-%dT%H:%M:%S"`, in that order.
    static let spellings: [Strptime] = [
        Strptime(pieces: [year, lit("-"), month, lit("-"), dayOfMonth], length: 8),
        Strptime(pieces: [year, lit("/"), month, lit("/"), dayOfMonth], length: 8),
        Strptime(pieces: [dayOfMonth, lit("."), month, lit("."), year], length: 8),
        Strptime(pieces: [year, lit("-"), month, lit("-"), dayOfMonth, .literal(.t), hour, lit(":"),
                          minute, lit(":"), second], length: 17),
    ]

    /// The day `text` spells, or `nil` where `strptime` raises `ValueError`: the pattern
    /// does not match, something is left after it, the day is not in the calendar, or
    /// the second is 60 or 61, which the pattern takes and `datetime` does not.
    func day(_ text: [UInt32]) -> Day? {
        var got = [Int](repeating: 0, count: 6)
        guard match(0, text, 0, &got) == text.count else { return nil }
        if got[Field.second.rawValue] > 59 { return nil }
        return try? Day.checked(got[Field.year.rawValue], got[Field.month.rawValue],
                                got[Field.day.rawValue])
    }

    /// Where the pattern from piece `k` on ends when matched at `at`, or `nil`.
    private func match(_ k: Int, _ s: [UInt32], _ at: Int, _ got: inout [Int]) -> Int? {
        if k == pieces.count { return at }
        switch pieces[k] {
        case .literal(let atom):
            guard at < s.count, atom.matches(s[at]) else { return nil }
            return match(k + 1, s, at + 1, &got)
        case .field(let field, let alternatives):
            for atoms in alternatives {
                guard at + atoms.count <= s.count,
                      zip(atoms, s[at...]).allSatisfy({ $0.matches($1) }) else { continue }
                got[field.rawValue] = PyText.int(s[at..<(at + atoms.count)])
                if let end = match(k + 1, s, at + atoms.count, &got) { return end }
            }
            return nil
        }
    }
}

/// `datetime.fromisoformat(text).date()` of CPython 3.13.5 (`datetime_fromisoformat` in
/// `Modules/_datetimemodule.c`), or `nil` where it raises `ValueError`.
///
/// The C code works on the text as UTF-8 bytes with a NUL after them, and so does this:
/// some of what it accepts (a NUL as the last character of a clock) follows from that
/// and from nothing else. The clock and the offset are read and checked because a wrong
/// one makes the whole text invalid, and then dropped: the day is the day as written,
/// not moved by the offset.
enum ISODateTime {
    static func day(_ text: [UInt32]) -> Day? {
        // `_sanitize_isoformat_str`: half a surrogate pair is allowed where the clock
        // may begin, and nowhere else.
        if text.count < 7 { return nil }
        var s = text
        for at in [7, 8, 10] {
            if at > s.count { break }
            if at < s.count, (0xD800...0xDFFF).contains(s[at]) {
                s[at] = 0x54
                break
            }
        }
        var b: [UInt8] = []
        b.reserveCapacity(s.count)
        for c in s {
            guard let scalar = Unicode.Scalar(c) else { return nil }
            b.append(contentsOf: Array(String(scalar).utf8))
        }
        let n = b.count
        func byte(_ k: Int) -> UInt8 { k < n ? b[k] : 0 }

        let separator = separatorLocation(b)
        guard separator >= 0, let date = Day.isoDate(b, length: separator) else { return nil }
        var hour = 0, minute = 0, second = 0
        if n > separator {
            // One character of any length, whatever it is.
            var p = separator
            let lead = byte(p)
            if lead & 0x80 == 0 {
                p += 1
            } else if lead & 0xF0 == 0xE0 {
                p += 3
            } else if lead & 0xF0 == 0xF0 {
                p += 4
            } else {
                p += 2
            }
            guard let clock = time(b, from: p) else { return nil }
            (hour, minute, second) = clock
        }
        // `check_date_args` and `check_time_args`. Hour 24 is not a time in 3.13.
        guard hour <= 23, minute <= 59, second <= 59 else { return nil }
        return try? Day.checked(date.year, date.month, date.day)
    }

    static func isDigit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }

    /// `_find_isoformat_datetime_separator`: where the date ends, told from its fifth
    /// and sixth characters. `YYYY-MM-DD` is 10 long, `YYYYMMDD` 8, and a week date 7, 8
    /// or 10.
    static func separatorLocation(_ b: [UInt8]) -> Int {
        let n = b.count
        func byte(_ k: Int) -> UInt8 { k < n ? b[k] : 0 }
        if n == 7 { return 7 }
        if byte(4) == 0x2D {
            guard byte(5) == 0x57 else { return 10 }
            if n < 8 { return -1 }
            if n > 8, byte(8) == 0x2D {
                if n == 9 { return -1 }
                // `YYYY-Www-##`: a hyphen at 8 before a clock, or a digit at 10 that is
                // the one character. CPython takes the hyphen.
                if n > 10, isDigit(byte(10)) { return 8 }
                return 10
            }
            return 8
        }
        guard byte(4) == 0x57 else { return 8 }
        // `YYYYWww` or `YYYYWwwd`: the clock's digits come in pairs.
        var at = 7
        while at < n, isDigit(byte(at)) { at += 1 }
        if at < 9 { return at }
        return at % 2 == 0 ? 7 : 8
    }

    /// `parse_isoformat_time`: the clock from byte `start` to the end, and after it an
    /// offset that has to be strictly less than a day either way. `nil` where CPython
    /// finds it malformed.
    static func time(_ b: [UInt8], from start: Int) -> (Int, Int, Int)? {
        let end = b.count
        func byte(_ k: Int) -> UInt8 { k < end ? b[k] : 0 }
        // The offset begins at the first `Z`, `+` or `-`. An empty clock is looked at
        // once all the same, which puts the search one past the end.
        var zone = start
        repeat {
            let c = byte(zone)
            if c == 0x5A || c == 0x2B || c == 0x2D { break }
            zone += 1
        } while zone < end

        guard let clock = fields(b, from: start, to: zone) else { return nil }
        if zone == end { return clock.more ? nil : (clock.h, clock.m, clock.s) }
        if byte(zone) == 0x5A {
            return byte(zone + 1) == 0 ? (clock.h, clock.m, clock.s) : nil
        }
        let sign = byte(zone) == 0x2D ? -1 : 1
        guard let offset = fields(b, from: zone + 1, to: end), !offset.more else { return nil }
        let seconds = sign * (offset.h * 3600 + offset.m * 60 + offset.s)
        // `new_timezone`. An offset of no whole second is UTC whatever its fraction.
        if seconds != 0 {
            let micro = seconds * 1_000_000 + sign * offset.micro
            guard micro > -86_400_000_000, micro < 86_400_000_000 else { return nil }
        }
        return (clock.h, clock.m, clock.s)
    }

    /// `parse_hh_mm_ss_ff` on the bytes from `start` up to `end`: `HH`, `HH:MM`,
    /// `HH:MM:SS` or the same with no colons, and a fraction after a point or a comma.
    /// `more` is CPython's return of 1: it stopped at a byte that is not the NUL at the
    /// end of the text. `nil` is its negative return.
    static func fields(_ b: [UInt8], from start: Int, to end: Int)
        -> (h: Int, m: Int, s: Int, micro: Int, more: Bool)?
    {
        func byte(_ k: Int) -> UInt8 { k < b.count ? b[k] : 0 }
        var p = start
        func digits(_ count: Int) -> Int? {
            var v = 0
            for _ in 0..<count {
                let c = byte(p)
                p += 1
                guard isDigit(c) else { return nil }
                v = v * 10 + Int(c - 0x30)
            }
            return v
        }
        var values = [0, 0, 0]
        var colons = true
        for i in 0..<3 {
            guard let v = digits(2) else { return nil }
            values[i] = v
            let c = byte(p)
            p += 1
            if i == 0 { colons = c == 0x3A }
            if p >= end { return (values[0], values[1], values[2], 0, c != 0) }
            if colons, c == 0x3A { continue }
            if c == 0x2E || c == 0x2C { break }
            if colons { return nil }  // a separator that is neither
            p -= 1
        }
        // The fraction: six digits at most are kept, and any more are passed over. With
        // three pairs read and no point, whatever follows is read as one all the same,
        // which is how `10:20:30:12` comes to be a time.
        let remains = end - p
        let take = min(remains, 6)
        guard var micro = digits(take) else { return nil }
        if take < 6 { micro *= [100_000, 10_000, 1000, 100, 10][take - 1] }
        while isDigit(byte(p)) { p += 1 }
        return (values[0], values[1], values[2], micro, byte(p) != 0)
    }
}
