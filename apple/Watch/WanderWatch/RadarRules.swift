import Foundation

/// A position as the radar takes it, from whichever `FixSource` supplied it.
struct WatchFix: Equatable, Sendable {
    var point: WatchPoint
    /// Reported horizontal error in metres; negative means the source has none.
    var accuracy: Double
    var timestamp: Date
}

/// Which way the wrist points, degrees from true north, with the compass's own error.
struct WatchHeading: Equatable, Sendable {
    var degrees: Double
    /// Degrees either way; negative means the compass has no valid reading.
    var accuracy: Double
}

/// How much the radar may say about where the wearer is. Every case but `live` changes
/// what is drawn: a confident dot from an old or coarse fix is worse than no radar.
enum FixQuality: Equatable {
    case none
    case live(accuracy: Double)
    /// Fresh but coarse: dots dimmed, the error said.
    case coarse(accuracy: Double)
    /// A usable fix that is getting old: dots dimmed, the age said.
    case stale(age: TimeInterval)
    /// Too old to place anything: no dots.
    case lost(age: TimeInterval)
    /// Too coarse to place anything, or no error reported: no dots.
    case unusable(accuracy: Double)

    /// Fresh enough to draw at all, and coarse enough to dim.
    static let freshAge: TimeInterval = 30
    static let lostAge: TimeInterval = 120
    static let fineAccuracy: Double = 30
    static let worstAccuracy: Double = 300

    static func of(_ fix: WatchFix?, now: Date) -> FixQuality {
        guard let fix else { return .none }
        let age = abs(now.timeIntervalSince(fix.timestamp))
        if age > lostAge { return .lost(age: age) }
        if fix.accuracy < 0 || fix.accuracy > worstAccuracy { return .unusable(accuracy: fix.accuracy) }
        if age > freshAge { return .stale(age: age) }
        return fix.accuracy > fineAccuracy ? .coarse(accuracy: fix.accuracy) : .live(accuracy: fix.accuracy)
    }

    var drawsDots: Bool {
        switch self {
        case .live, .coarse, .stale: true
        case .none, .lost, .unusable: false
        }
    }
    var dimmed: Bool { if case .live = self { false } else { true } }

    /// One short phrase for the screen; nil when there is nothing to warn about.
    var note: String? {
        switch self {
        case .none: "No position yet"
        case .live: nil
        case .coarse(let a): "Rough fix ±\(Int(a.rounded())) m"
        case .stale(let age): "Fix \(Self.ageText(age)) old"
        case .lost(let age): "No fix for \(Self.ageText(age))"
        case .unusable(let a): a < 0 ? "No usable position" : "Fix too rough ±\(Int(a.rounded())) m"
        }
    }

    /// The same, short enough to share a line with a distance.
    var shortNote: String? {
        switch self {
        case .live, .none, .lost, .unusable: nil
        case .coarse(let a): "fix ±\(Int(a.rounded())) m"
        case .stale(let age): "fix \(Self.ageText(age)) old"
        }
    }

    static func ageText(_ age: TimeInterval) -> String {
        age < 90 ? "\(Int(age.rounded())) s" : "\(Int((age / 60).rounded())) min"
    }
}

/// Whether the dial can turn with the wrist.
enum HeadingMode: Equatable {
    case headingUp(degrees: Double, rough: Bool)
    case northUp(reason: NorthUpReason)

    enum NorthUpReason: Equatable { case noCompass, uncalibrated }

    /// Worse than this, the compass is not trusted at all; worse than `roughAccuracy`, it
    /// is used and said to be rough.
    static let worstAccuracy: Double = 45
    static let roughAccuracy: Double = 20

    static func of(_ heading: WatchHeading?) -> HeadingMode {
        guard let heading else { return .northUp(reason: .noCompass) }
        guard heading.accuracy >= 0, heading.accuracy <= worstAccuracy else {
            return .northUp(reason: .uncalibrated)
        }
        return .headingUp(degrees: RadarGeometry.normalized(heading.degrees), rough: heading.accuracy > roughAccuracy)
    }

    var degrees: Double? { if case .headingUp(let d, _) = self { d } else { nil } }

    /// The words drawn under the top of the dial.
    var dialLines: [String] {
        switch self {
        case .headingUp(_, let rough): rough ? ["compass rough"] : []
        case .northUp(.noCompass): ["north-up"]
        case .northUp(.uncalibrated): ["north-up"]
        }
    }

    var note: String? {
        switch self {
        case .headingUp(_, let rough): rough ? "Compass rough" : nil
        case .northUp(.noCompass): "North-up"
        case .northUp(.uncalibrated): "North-up · calibrate"
        }
    }
}

/// The wrist alert's rules, with no state of their own, as `RideAlertGate` is on the
/// phone: the same 20 m / 15 s fix, once per pending stop, at the phone's radius.
enum WatchAlertGate {
    static let worstAccuracy: Double = 20
    static let oldestFix: TimeInterval = 15

    static func usable(_ fix: WatchFix, now: Date) -> Bool {
        (0...worstAccuracy).contains(fix.accuracy) && abs(fix.timestamp.timeIntervalSince(now)) <= oldestFix
    }

    /// Pending stops within the day's alert radius that have not had their alert.
    static func due(_ day: WatchDay, fix: WatchFix, now: Date, alerted: Set<String>) -> [WatchStop] {
        guard usable(fix, now: now) else { return [] }
        return day.pending.filter { stop in
            !alerted.contains(stop.id)
                && (stop.nearest(to: fix.point)?.distance ?? .infinity) <= day.alertRadius
        }
    }

    /// What survives a new day from the phone: a stop keeps its "already alerted" only if
    /// it is the same day and the stop stayed pending. A stop the owner set back to To go
    /// (from Done or Later) may alert again, as `RideModel` allows on the phone.
    static func carryOver(_ alerted: Set<String>, from old: WatchDay?, to new: WatchDay) -> Set<String> {
        guard let old, old.day == new.day else { return [] }
        let wasPending = Set(old.pending.map(\.id))
        return alerted.filter { id in wasPending.contains(id) && new.pending.contains { $0.id == id } }
    }
}
