#if DEBUG
import CoreLocation
import Foundation

/// The arithmetic of a stop's approach, with no state and no view: the bearing from a fix
/// to a place, the words for it, how good the numbers are and what the pin is. Facts about
/// distance and direction only: nothing here says the owner is at a place or has been.
enum RideApproach {
    /// Metres of the sphere the bearings and the nearby search use.
    static let earthRadius = 6_371_008.8
    /// Places of one stop closer together than this are one pin: one approach.
    static let samePin = 15.0
    /// A fix older than this is said to be old, beside the distance it gives.
    static let oldFix: TimeInterval = 30

    // MARK: distance and bearing

    static func distance(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let p = Double.pi / 180
        let dLat = (bLat - aLat) * p, dLon = (bLon - aLon) * p
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(aLat * p) * cos(bLat * p) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// The initial great-circle bearing from a to b, in degrees clockwise from true north,
    /// 0 ..< 360. Across the antimeridian the short way round.
    static func bearing(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let p = Double.pi / 180
        let φ1 = aLat * p, φ2 = bLat * p, Δλ = (bLon - aLon) * p
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        return normalized(atan2(y, x) / p)
    }

    /// 0 ..< 360.
    static func normalized(_ degrees: Double) -> Double {
        let r = degrees.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : (r == 360 ? 0 : r)
    }

    /// Where the place is from where the phone points: -180 ..< 180, negative to the left.
    static func relative(bearing: Double, heading: Double) -> Double {
        let r = normalized(bearing - heading)
        return r >= 180 ? r - 360 : r
    }

    static let compassWords = ["north", "north-east", "east", "south-east",
                               "south", "south-west", "west", "north-west"]

    /// The eight-point compass word for a bearing: each word covers 45°, centred on it.
    static func word(_ bearing: Double) -> String {
        compassWords[Int((normalized(bearing) + 22.5) / 45) % 8]
    }

    // MARK: how good the numbers are

    /// "300 m", "40 m", "1.2 km": metres under 100, tens of metres under a kilometre.
    static func distanceText(_ metres: Double) -> String {
        if metres < 100 { return "\(Int(metres.rounded())) m" }
        if metres < 1000 {
            let tens = Int((metres / 10).rounded()) * 10
            return tens >= 1000 ? "1.0 km" : "\(tens) m"
        }
        if metres < 10_000 { return String(format: "%.1f km", metres / 1000) }
        return "\(Int((metres / 1000).rounded())) km"
    }

    /// The distance as it can honestly be said: when it is not more than the fix's
    /// reported error, only that it is within that error.
    static func honestDistance(_ metres: Double, accuracy: Double) -> (text: String, withinError: Bool) {
        let error = max(1, Int(accuracy.rounded(.up)))
        if metres <= accuracy { return ("Within the GPS's ±\(error) m", true) }
        return (distanceText(metres), false)
    }

    /// "GPS ±8 m · fix 3 s old".
    static func fixText(accuracy: Double, age: TimeInterval) -> String {
        "GPS ±\(max(1, Int(accuracy.rounded(.up)))) m · fix \(ageText(age)) old"
    }

    static func ageText(_ age: TimeInterval) -> String {
        let s = max(0, Int(age.rounded()))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" }
        return "\(s / 3600) h"
    }

    // MARK: what the pin is

    /// `_decimals` (Python, and `Grade.decimals` in the Swift core): the decimals in the
    /// float's shortest form, which is how the source wrote it, less any trailing zeros it
    /// had (the KML reader keeps the number, not its text). Negative for a number with an
    /// exponent and no fraction that long; 0 for one that is not finite.
    static func decimals(_ x: Double) -> Int {
        guard x.isFinite else { return 0 }
        let repr = "\(x)"
        var mantissa = Substring(repr)
        var exponent = 0
        if let e = repr.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = repr[..<e]
            exponent = Int(repr[repr.index(after: e)...]) ?? 0
        }
        var fraction = mantissa.firstIndex(of: ".").map { mantissa.distance(from: $0, to: mantissa.endIndex) - 1 } ?? 0
        // Both Swift and Python write a whole number as "27.0", which `_decimals` counts as
        // one; here it is none, since a pin written "27" or "27.0" is good to a degree at best.
        if mantissa.hasSuffix(".0") { fraction = 0 }
        return fraction - exponent
    }

    /// The coarser of a coordinate's two numbers decides how good it is.
    static func decimals(latitude: Double, longitude: Double) -> Int {
        min(decimals(latitude), decimals(longitude))
    }

    /// The fewest decimals whose count can be trusted. The KML reader keeps the number, not
    /// its text, so `27.000000` arrives as `27.0`: a shorter form may be trailing zeros
    /// lost, and says nothing either way. Four decimals or more were really written.
    static let trustedDecimals = 4

    /// One step of the last decimal of latitude, in metres, for a count that can be trusted
    /// (`trustedDecimals` or more); nil otherwise. The resolution of the written number, not
    /// how well the pin was placed.
    static func resolutionMetres(decimals: Int) -> Double? {
        decimals >= trustedDecimals ? 111_195 / pow(10, Double(decimals)) : nil
    }

    /// What can truly be said of the written coordinate: with four decimals or more, its
    /// resolution; with fewer, nothing (trailing zeros may have been lost on the way).
    /// Digits are never the pin's accuracy, which nothing here knows.
    static func resolutionText(decimals: Int) -> String? {
        guard let metres = resolutionMetres(decimals: decimals) else { return nil }
        let size = metres >= 5 ? "about \(Int((metres / 10).rounded()) * 10) m"
            : metres >= 0.5 ? "about \(Int(metres.rounded())) m" : "under a metre"
        return "Written to \(decimals) decimals: a resolution of \(size) at best. "
            + "That is the number's resolution, not how well the pin was placed"
    }

    // MARK: the targets of one stop

    /// The places of a stop to approach, nearest first; a place within `samePin` of one
    /// already listed is the same pin and is not listed again.
    static func targets(_ places: [RidePlace], latitude: Double, longitude: Double) -> [RidePlace] {
        let sorted = places.filter { !$0.isReference }.sorted {
            let a = distance(latitude, longitude, $0.coordinate.latitude, $0.coordinate.longitude)
            let b = distance(latitude, longitude, $1.coordinate.latitude, $1.coordinate.longitude)
            return a == b ? $0.id < $1.id : a < b
        }
        var out: [RidePlace] = []
        for place in sorted where !out.contains(where: {
            distance($0.coordinate.latitude, $0.coordinate.longitude,
                     place.coordinate.latitude, place.coordinate.longitude) < samePin
        }) { out.append(place) }
        return out
    }

    /// The first lines of a place's imported notes that are not the import's own
    /// bookkeeping (the series and id, the stop's number): the visit conditions, as written.
    static func conditions(_ notes: String, lines: Int = 2) -> String? {
        let kept = notes.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty
                    && line.range(of: #"\(серия\s+\d+\),\s*id\s+\d+"#, options: .regularExpression) == nil
                    && line.range(of: #"^остановка\s+\d+\s+из\s+\d+\s*$"#, options: .regularExpression) == nil
            }
        guard !kept.isEmpty else { return nil }
        return kept.prefix(lines).joined(separator: "\n")
    }

    // MARK: which heading turns the arrow

    /// The heading the arrow may be turned by: a true one, with the window upright. The
    /// bearings are from true north, so a magnetic heading would turn the arrow off by the
    /// local declination (20° in places); with only that, the direction is in words.
    static func arrowHeading(_ heading: RideHeading?, upright: Bool) -> Double? {
        guard upright, let heading, heading.isTrue else { return nil }
        return heading.degrees
    }

    // MARK: one reading

    /// What the approach section shows for one place from one fix: computed whole, so the
    /// tests see what the screen sees.
    struct Reading: Equatable {
        let distance: Double
        let distanceText: String
        /// The distance is not more than the fix's error: no direction is given.
        let withinError: Bool
        let bearing: Double
        /// "north-east", or nil inside the error.
        let word: String?
        /// Degrees to turn the arrow from the top of the phone, or nil without a heading.
        let arrow: Double?
        let fixText: String
        let oldFix: Bool
    }

    static func reading(fixLatitude: Double, fixLongitude: Double, accuracy: Double, age: TimeInterval,
                        place: RideCoordinate, heading: Double?) -> Reading {
        let d = distance(fixLatitude, fixLongitude, place.latitude, place.longitude)
        let b = bearing(fixLatitude, fixLongitude, place.latitude, place.longitude)
        let honest = honestDistance(d, accuracy: accuracy)
        return Reading(distance: d, distanceText: honest.text, withinError: honest.withinError, bearing: b,
                       word: honest.withinError ? nil : word(b),
                       arrow: honest.withinError ? nil : heading.map { relative(bearing: b, heading: $0) },
                       fixText: fixText(accuracy: accuracy, age: age), oldFix: age > oldFix)
    }
}
#endif
