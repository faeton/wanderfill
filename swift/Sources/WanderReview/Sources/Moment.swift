import Foundation
import WanderModel

/// A moment to the microsecond on some clock, as Python's `datetime` holds one
/// (docs/swift-rebuild.md, section 5.3).
///
/// It does not say whose clock. A photo has two of them: the clock where it was taken,
/// which dates it, and UTC, which orders it and gives a speed. They are kept as two
/// moments with the seconds between them (`PhotoAsset.zone`), never as one `Date` that
/// would be read in whatever zone this device is in today.
///
/// Whole microseconds, because what Python counts in (durations, a quarter of an hour, a
/// speed between two photos) has to come out the same here.
public struct Moment: Sendable, Hashable, Comparable, CustomStringConvertible {
    /// Microseconds since 1970-01-01T00:00:00 on this moment's clock.
    public let micros: Int64

    public init(micros: Int64) { self.micros = micros }

    /// `datetime.fromtimestamp(seconds, timezone.utc)`: to the nearest microsecond, a
    /// half going to the even one, as CPython rounds a float of seconds.
    public init(unixSeconds seconds: Double) {
        var whole = seconds.rounded(.towardZero)
        var part = (seconds - whole) * 1e6
        var rounded = part.rounded(.toNearestOrAwayFromZero)
        if abs(part - rounded) == 0.5 { rounded = 2.0 * (part / 2.0).rounded(.toNearestOrAwayFromZero) }
        part = rounded
        if part >= 1e6 {
            part -= 1e6
            whole += 1.0
        } else if part < 0 {
            part += 1e6
            whole -= 1.0
        }
        micros = Int64(whole) * 1_000_000 + Int64(part)
    }

    /// `datetime(year, month, day, hour, minute, second, microsecond)`
    public init(_ day: Day, hour: Int = 0, minute: Int = 0, second: Int = 0, microsecond: Int = 0) {
        let seconds = Int64(day.daysSince1970) * 86_400 + Int64(hour * 3600 + minute * 60 + second)
        micros = seconds * 1_000_000 + Int64(microsecond)
    }

    public static func < (a: Moment, b: Moment) -> Bool { a.micros < b.micros }

    /// `datetime.date()`
    public var day: Day { Day(daysSince1970: Int(Self.floorDiv(micros, 86_400_000_000))) }

    /// Microseconds since the midnight that began `day`.
    public var microsOfDay: Int64 { micros - Self.floorDiv(micros, 86_400_000_000) * 86_400_000_000 }

    /// `(self - other).total_seconds()`
    public func seconds(since other: Moment) -> Double { Double(micros - other.micros) / 1e6 }

    /// `self + timedelta(seconds=n)`, for whole seconds: a zone.
    public func adding(seconds: Int) -> Moment { Moment(micros: micros + Int64(seconds) * 1_000_000) }

    /// `datetime.isoformat()` of a datetime with no zone: `2026-12-09T10:00:00`, and the
    /// microseconds after a point when there are any.
    public var description: String {
        let of = microsOfDay
        let (s, us) = (of / 1_000_000, of % 1_000_000)
        func two(_ n: Int64) -> String { n < 10 ? "0\(n)" : "\(n)" }
        var out = "\(day)T\(two(s / 3600)):\(two(s / 60 % 60)):\(two(s % 60))"
        if us != 0 {
            let digits = String(us)
            out += "." + String(repeating: "0", count: 6 - digits.count) + digits
        }
        return out
    }

    /// Python's `//`: towards minus infinity, where Swift's `/` goes towards zero.
    static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }
}
