import Foundation

/// One stop placed on the dial.
struct RadarDot: Equatable, Identifiable {
    var id: String
    var order: Int
    var name: String
    var distance: Double
    /// True bearing from the wearer.
    var bearing: Double
    /// Bearing on the dial (relative to the heading, or to north when north-up).
    var relative: Double
    var position: RadarGeometry.DialPosition
    var nearest: Bool

    var distanceText: String { RadarGeometry.distanceText(distance) }
    /// "Ahu Tahai · 240 m"
    var line: String { "\(name) · \(distanceText)" }
}

/// Everything the radar screen draws, computed from the day, the fix, the heading and the
/// range, with nothing of its own. The view only paints it; the tests read it.
struct RadarSnapshot: Equatable {
    enum Status: Equatable {
        /// No day from the phone (and no fixture).
        case noTrip
        /// A day, but none of its stops is still to go.
        case allDone(count: Int)
        /// No fix that can place anything: says why in `fixNote`.
        case noPosition
        case radar
    }

    var status: Status
    var heading: HeadingMode
    var quality: FixQuality
    var range: Double
    var rings: [Ring]
    /// Inside the range.
    var dots: [RadarDot]
    /// Beyond the range: marks on the rim.
    var marks: [RadarDot]
    var nearest: RadarDot?
    /// Where north is on the dial, for the "N".
    var north: Double
    /// The fix's error as a fraction of the dial's radius (0 when unknown), capped at 1.
    var accuracyFraction: Double
    /// Stops of the day that are Done or Later: not drawn, counted.
    var setAside: Int

    struct Ring: Equatable { var fraction: Double; var label: String }

    var dimmed: Bool { quality.dimmed }
    /// The warnings, most important first: position, then heading.
    var notes: [String] { [quality.note, heading.note].compactMap { $0 } }

    static func make(day: WatchDay?, fix: WatchFix?, heading: WatchHeading?, rangeIndex: Int,
                     now: Date) -> RadarSnapshot {
        let mode = HeadingMode.of(heading)
        let quality = FixQuality.of(fix, now: now)
        let range = RadarGeometry.range(at: rangeIndex)
        let rings = RadarGeometry.rings(for: range).map { Ring(fraction: $0.fraction, label: $0.label) }
        var snap = RadarSnapshot(status: .noTrip, heading: mode, quality: quality, range: range, rings: rings,
                                 dots: [], marks: [], nearest: nil,
                                 north: RadarGeometry.relative(bearing: 0, heading: mode.degrees),
                                 accuracyFraction: 0, setAside: 0)
        guard let day else { return snap }
        let pending = day.pending
        snap.setAside = day.stops.count - pending.count
        guard !pending.isEmpty else { snap.status = .allDone(count: day.stops.count); return snap }
        guard let fix, quality.drawsDots else { snap.status = .noPosition; return snap }
        snap.status = .radar
        snap.accuracyFraction = fix.accuracy > 0 ? min(1, fix.accuracy / range) : 0

        var placed: [RadarDot] = pending.compactMap { stop in
            guard let near = stop.nearest(to: fix.point) else { return nil }
            let bearing = RadarGeometry.bearing(from: fix.point, to: near.point)
            let relative = RadarGeometry.relative(bearing: bearing, heading: mode.degrees)
            return RadarDot(id: stop.id, order: stop.order, name: stop.name, distance: near.distance,
                            bearing: bearing, relative: relative,
                            position: RadarGeometry.dialPosition(distance: near.distance, relativeBearing: relative,
                                                                 range: range),
                            nearest: false)
        }
        placed.sort { $0.distance == $1.distance ? $0.order < $1.order : $0.distance < $1.distance }
        if !placed.isEmpty { placed[0].nearest = true; snap.nearest = placed[0] }
        snap.dots = placed.filter { !$0.position.beyond }
        snap.marks = placed.filter(\.position.beyond)
        return snap
    }

    /// The pending stops nearest first, for the list; empty when no fix can place them.
    var byDistance: [RadarDot] { (dots + marks).sorted { $0.distance < $1.distance } }
}
