#if DEBUG
import CoreLocation
import Foundation

/// The rules of a trip's proximity alerts, with no state of their own: which fix counts,
/// which stops are due, and what the alert says. `RideModel` holds the state and sends.
enum RideAlertGate {
    /// Reported error, in metres, above which a fix is not used.
    static let worstAccuracy: CLLocationAccuracy = 20
    /// Seconds from now, either way, beyond which a fix is not used.
    static let oldestFix: TimeInterval = 15

    static func usable(_ location: CLLocation, now: Date) -> Bool {
        (0...worstAccuracy).contains(location.horizontalAccuracy)
            && abs(location.timestamp.timeIntervalSince(now)) <= oldestFix
    }

    /// The stops within `radius` of the fix among those `eligible` (the caller's own
    /// rules: the day, the progress, what was already alerted or is being sent).
    static func due(_ stops: [RideStop], at location: CLLocation, radius: Double,
                    eligible: (RideStop) -> Bool) -> [RideStop] {
        stops.filter { !$0.isReference && eligible($0) && $0.distance(from: location) <= radius }
    }

    static func message(for stops: [RideStop], radius: Double) -> (title: String, body: String) {
        stops.count == 1
            ? ("Nearby: \(stops[0].name)", "Within \(Int(radius)) m. Open Trips for access notes.")
            : ("\(stops.count) trip stops nearby", stops.map(\.name).joined(separator: " · "))
    }
}
#endif
