#if DEBUG || WATCH_APP
import Foundation

/// The radar's arithmetic, with no state and no framework: bearings, distances, where a
/// stop sits on the dial, the range steps and how a distance or a direction is said.
enum RadarGeometry {
    /// Mean Earth radius (IUGG), metres.
    static let earthRadius = 6_371_008.8

    /// Great-circle distance in metres (haversine).
    static func distance(_ a: WatchPoint, _ b: WatchPoint) -> Double {
        let φ1 = rad(a.latitude), φ2 = rad(b.latitude)
        let dφ = φ2 - φ1, dλ = rad(b.longitude - a.longitude)
        let h = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from `a` to `b`, degrees clockwise from true north, in [0, 360).
    static func bearing(from a: WatchPoint, to b: WatchPoint) -> Double {
        let φ1 = rad(a.latitude), φ2 = rad(b.latitude), dλ = rad(b.longitude - a.longitude)
        let y = sin(dλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)
        return normalized(atan2(y, x) * 180 / .pi)
    }

    /// Where a bearing points on a dial whose top is `heading`: (-180, 180], negative to
    /// the left. With no heading the dial is north-up and this is the bearing itself.
    static func relative(bearing: Double, heading: Double?) -> Double {
        var r = normalized(bearing - (heading ?? 0))
        if r > 180 { r -= 360 }
        return r
    }

    static func normalized(_ degrees: Double) -> Double {
        let r = degrees.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// A stop's place on a dial of unit radius: `fraction` 0 at the wearer, 1 on the rim,
    /// `x` right and `y` down (screen coordinates). Beyond the range it is pinned to the
    /// rim and `beyond` is true: drawn as a mark there, not as a dot.
    struct DialPosition: Equatable {
        var fraction: Double
        var x: Double
        var y: Double
        var beyond: Bool
    }

    static func dialPosition(distance: Double, relativeBearing: Double, range: Double) -> DialPosition {
        let beyond = distance > range
        let f = beyond ? 1 : max(0, distance / range)
        let a = rad(relativeBearing)
        return DialPosition(fraction: f, x: f * sin(a), y: -f * cos(a), beyond: beyond)
    }

    // MARK: the range the Digital Crown steps through

    static let ranges: [Double] = [100, 200, 500, 1000, 2000, 5000]
    static let defaultRangeIndex = 2

    static func rangeIndex(_ i: Int) -> Int { min(max(i, 0), ranges.count - 1) }
    static func range(at i: Int) -> Double { ranges[rangeIndex(i)] }

    /// The rings drawn for a range: half of it and all of it, each with its words.
    static func rings(for range: Double) -> [(fraction: Double, label: String)] {
        [(0.5, distanceText(range / 2, exact: true)), (1, distanceText(range, exact: true))]
    }

    // MARK: words

    /// "45 m", "240 m", "1.2 km", "12 km". Rounded to what a walker can use; `exact` is for
    /// ring labels, which are round numbers already.
    static func distanceText(_ metres: Double, exact: Bool = false) -> String {
        if metres < 1000 {
            let step: Double = exact ? 1 : (metres < 100 ? 5 : 10)
            return "\(Int((metres / step).rounded() * step)) m"
        }
        let km = metres / 1000
        if km >= 10 { return "\(Int(km.rounded())) km" }
        let tenth = (km * 10).rounded() / 10
        return tenth == tenth.rounded() ? "\(Int(tenth)) km" : String(format: "%.1f km", tenth)
    }

    private static let points8 = ["north", "north-east", "east", "south-east",
                                  "south", "south-west", "west", "north-west"]

    /// The compass point of a bearing in words: "north-east".
    static func compassWord(_ bearing: Double) -> String {
        points8[Int((normalized(bearing) + 22.5) / 45) % 8]
    }

    /// Where it is relative to the wearer's facing, in words: "ahead", "right", "behind".
    static func relativeWord(_ relative: Double) -> String {
        switch abs(relative) {
        case ..<22.5: "ahead"
        case ..<67.5: relative < 0 ? "ahead left" : "ahead right"
        case ..<112.5: relative < 0 ? "left" : "right"
        case ..<157.5: relative < 0 ? "behind left" : "behind right"
        default: "behind"
        }
    }

    private static func rad(_ d: Double) -> Double { d * .pi / 180 }
}
#endif
