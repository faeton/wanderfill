#if DEBUG
import CoreLocation
import Foundation

/// What happens in a trip session, told to whoever listens (`RideModel.events`).
/// The trip works the same with nobody listening. An event is a diagnostic of the
/// trial: it is never evidence of a visit and never leaves the phone by itself.
enum RideEvent {
    /// Start trip was accepted for a day.
    case sessionStarted(day: String, radius: Double, pending: Int)
    /// Stop trip, a lost permission, or a new import ended the session.
    case sessionStopped(reason: String)
    /// A fix that passed the accuracy and freshness limits.
    case fixAccepted(CLLocation)
    /// A fix that did not pass; `age` is seconds, negative when the fix is from the future.
    case fixRejected(accuracy: Double, age: TimeInterval)
    /// Core Location reported an error.
    case gpsFailed(String)
    /// A proximity alert was handed to iOS. `distances` is metres, in the order of `stops`.
    case alertSent(stops: [String], distances: [Double], accuracy: Double)
    /// An arrival or leaving alert was handed to iOS (the approach is `alertSent`).
    /// `distances` is metres, in the order of `stops`.
    case followUpSent(kind: RideAlertKind, stops: [String], distances: [Double], accuracy: Double)
    /// The owner tapped Done or Later on a trip alert; `progressChanged` follows.
    case alertAnswered(stop: String, to: RideProgress)
    /// iOS refused the alert, or notifications were off.
    case alertFailed(stops: [String])
    /// The owner changed a stop's state. `distance` is to the stop at that moment, when a
    /// fix was held.
    case progressChanged(stop: String, to: RideProgress, distance: Double?, accuracy: Double?)
    /// The owner moved a stop to a day.
    case dayAssigned(stop: String, day: String)
    /// A KML was saved as the active trip.
    case imported(places: Int, stops: Int)
}

@MainActor protocol RideEventSink: AnyObject {
    func record(_ event: RideEvent, at time: Date)
}
#endif
