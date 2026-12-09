import Foundation
import WanderModel

// Deciding whether a coordinate represents a visit (`grade.py`).
//
// A coordinate inside a boundary proves a camera was there. It does not prove a person
// was. The four ways that goes wrong, in the order they were met: an aircraft (a photo
// from seat 27A lands in a cell exactly like a week on the ground); an airside transit
// (slow, so only the time spread catches it); a single stray point; and a frozen fix (a
// phone stamping one stale coordinate on every photo for hours in flight, so a run of
// photos with exactly one coordinate counts once, at the first).
//
// Not a classifier, and the thresholds are not laws. High-speed rail runs at 200 to 350
// km/h, so the aircraft test flags a Shinkansen day as airborne: that is why the verdict
// is "hold for a human" and never "reject". Somebody else's photo is not among the four:
// nothing here can see it. `PhotoAsset.origin` can.

/// One observation: where, when, and whether the time is real (`Fix`).
public struct Fix: Sendable, Hashable {
    public let lat: Double
    public let lon: Double
    public let day: Day
    /// `nil` for a day-level row: no clock within the day, and so no speed.
    public let at: Moment?

    public init(lat: Double, lon: Double, day: Day, at: Moment? = nil) {
        self.lat = lat
        self.lon = lon
        self.day = day
        self.at = at
    }
}

/// `Verdict`. `ok` means the evidence stands on its own. Not `ok` means **hold it for the
/// owner**, which is not the same as rejecting it: on one profile the held pile included
/// a real city, on a single undated row.
public struct Verdict: Sendable, Equatable {
    public let ok: Bool
    public let reason: String
    public let days: Int
    public let points: Int
    public let spanHours: Double
    public let fastLegs: Int
    public let timedLegs: Int
    /// Photos counted with the first of their run, not on their own.
    public let repeated: Int
}

public enum Grade {
    /// Above this, consecutive timestamped points are travel no person makes on the
    /// ground, except by high-speed rail, which is the documented false positive.
    public static let fastKmh = 200.0
    /// A single day needs this many points over this many hours to stand alone.
    public static let loneDayPoints = 10
    public static let loneDayHours = 2.0
    /// A coordinate with no more decimals than this was rounded on the way here, and
    /// rounded coordinates repeat whenever somebody stays within ten metres.
    public static let roundedDecimals = 4

    /// `km`: great-circle distance. Local enough for a leg between two photos. Not
    /// `TileMath.haversineKm`: another radius, and Python's own order of operations.
    public static func km(_ a: (lat: Double, lon: Double), _ b: (lat: Double, lon: Double)) -> Double {
        let r = 6371.0, p = Double.pi / 180
        // `** 2` is the C library's `pow`, which is not always `x * x`.
        return 2 * r * asin(sqrt(
            pow(sin((b.lat - a.lat) * p / 2), 2)
                + cos(a.lat * p) * cos(b.lat * p) * pow(sin((b.lon - a.lon) * p / 2), 2)))
    }

    /// `_decimals`: the decimals in the float's shortest repr, which is how the source
    /// wrote it. Negative for a number written with an exponent and no fraction that
    /// long (`1e+16`). 0 for one that is not finite, where Python falls over.
    static func decimals(_ x: Double) -> Int {
        guard x.isFinite else { return 0 }
        let repr = PythonFloat.repr(x)
        var mantissa = Substring(repr)
        var exponent = 0
        if let e = repr.firstIndex(of: "e") {
            mantissa = repr[..<e]
            exponent = Int(repr[repr.index(after: e)...]) ?? 0
        }
        let fraction = mantissa.firstIndex(of: ".").map { mantissa.distance(from: $0, to: mantissa.endIndex) - 1 } ?? 0
        return fraction - exponent
    }

    /// `_timed`: the fixes with a clock, by it; those of one instant in the order given.
    static func timed(_ fixes: [Fix]) -> [Fix] {
        fixes.enumerated().filter { $0.element.at != nil }
            .sorted { ($0.element.at!, $0.offset) < ($1.element.at!, $1.offset) }
            .map(\.element)
    }

    /// `_runs`: the timed fixes in order, with a coordinate that repeats gathered into
    /// one run. Only consecutive, exactly equal, unrounded coordinates make a run: two
    /// GPS readings of one place nearly always differ past the fourth decimal, two copies
    /// of one reading never do. Untimed fixes are not here, so they neither join a run
    /// nor break one.
    static func runs(_ fixes: [Fix]) -> [[Fix]] {
        var runs: [[Fix]] = []
        for f in timed(fixes) {
            if let last = runs.last?.last, f.lat == last.lat, f.lon == last.lon,
               max(decimals(f.lat), decimals(f.lon)) > roundedDecimals
            {
                runs[runs.count - 1].append(f)
                continue
            }
            runs.append([f])
        }
        return runs
    }

    /// `looks_airborne`: the fast legs and the timed legs between consecutive
    /// timestamped fixes that differ.
    ///
    /// A leg is two fixes next to each other in time, at different coordinates and at
    /// different times. Untimed fixes are skipped, not assumed simultaneous: pairing two
    /// day-level rows would imply a speed the data never measured. Two fixes at one
    /// coordinate are no leg either, rounded or not: a place that repeats would outvote
    /// the jump that shows the aircraft. The jump is timed from the last of them.
    public static func looksAirborne(_ fixes: [Fix], fastKmh: Double = fastKmh) -> (fast: Int, legs: Int) {
        var fast = 0, legs = 0
        let timed = timed(fixes)
        for (a, b) in zip(timed, timed.dropFirst()) {
            if a.lat == b.lat, a.lon == b.lon { continue }
            let seconds = b.at!.seconds(since: a.at!)
            if seconds <= 0 { continue }
            legs += 1
            if km((a.lat, a.lon), (b.lat, b.lon)) / (seconds / 3600) > fastKmh { fast += 1 }
        }
        return (fast, legs)
    }

    /// `grade`: was somebody there, on this evidence?
    ///
    /// Days, points and span are counted with each run of one repeated coordinate taken
    /// once, at its first photo. If what is left still stands, so does the verdict: a
    /// burst in one spot does not hold a day that moves.
    ///
    /// Give it the raw coordinate, not a rounded one: the repeat is seen only where a
    /// coordinate has more than four decimals.
    public static func grade(_ fixes: [Fix], fastKmh: Double = fastKmh,
                             loneDayPoints: Int = loneDayPoints,
                             loneDayHours: Double = loneDayHours) -> Verdict
    {
        if fixes.isEmpty {
            return Verdict(ok: false, reason: "no coordinates", days: 0, points: 0, spanHours: 0.0,
                           fastLegs: 0, timedLegs: 0, repeated: 0)
        }
        let timed = runs(fixes).map { $0[0] }
        let kept = timed + fixes.filter { $0.at == nil }
        let repeated = fixes.count - kept.count
        let days = Set(kept.map(\.day)).count
        let span = timed.isEmpty ? 0.0 : timed[timed.count - 1].at!.seconds(since: timed[0].at!) / 3600
        let (fast, legs) = looksAirborne(fixes, fastKmh: fastKmh)
        let flying = legs > 0 && Double(fast) / Double(legs) >= 0.5
        func verdict(_ ok: Bool, _ reason: String) -> Verdict {
            Verdict(ok: ok, reason: reason, days: days, points: kept.count, spanHours: span,
                    fastLegs: fast, timedLegs: legs, repeated: repeated)
        }
        var note = ""
        if repeated != 0 {
            note = "; one coordinate repeated, so \(repeated) more photo(s) counted only with the "
                + "first of their run — it may be a frozen fix, or a phone lying still"
        }
        if flying {
            return verdict(false, "\(fast)/\(legs) legs above \(fixed(fastKmh, 0)) km/h — airborne, "
                + "or high-speed rail" + note)
        }
        if days >= 2 { return verdict(true, "\(days) distinct days") }
        if kept.count >= loneDayPoints, span >= loneDayHours {
            return verdict(true, "one day, \(kept.count) points over \(fixed(span, 1))h at ground speed")
        }
        var detail = "single day, \(kept.count) point(s)"
        if span != 0 { detail += ", span \(fixed(span * 60, 0)) min" }
        return verdict(false, detail + note)
    }

    /// `f"{x:.Nf}"`: to so many decimals as the exact value says, as the C library and
    /// Python both print a double.
    static func fixed(_ x: Double, _ decimals: Int) -> String {
        if x.isNaN { return "nan" }
        if x.isInfinite { return x < 0 ? "-inf" : "inf" }
        return String(format: "%.\(decimals)f", x)
    }
}
