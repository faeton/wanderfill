#if DEBUG
import Combine
import Foundation
import UIKit
import UserNotifications

/// A trip alert's notification: its level, its actions and what a tap on it means.
/// Local only: a request carries a stop's id from the KML and nothing else, no coordinate,
/// no account data (the common rule 6).
enum RideNotifications {
    /// Every trip alert's identifier starts with this; the probe's start with "nearby-probe-".
    static let prefix = "ride-alert-"
    static let thread = "wanderfill-trip"
    /// One stop: Done and Later on the lock screen, a banner and a mirrored watch alert.
    static let singleCategory = "ride.stop"
    /// Several stops: no action that changes a stop, only opening the app.
    static let groupCategory = "ride.stops"
    static let doneAction = "ride.done"
    static let laterAction = "ride.later"
    static let stopKey = "stop"

    /// Neither action asks for the phone to be unlocked: each changes only local progress,
    /// which the owner can set back in the app, and a pocket or a watch is where it is used.
    /// Neither opens the app: the change is made in the background.
    static var categories: Set<UNNotificationCategory> {
        let done = UNNotificationAction(identifier: doneAction, title: "Done", options: [])
        let later = UNNotificationAction(identifier: laterAction, title: "Later", options: [])
        return [UNNotificationCategory(identifier: singleCategory, actions: [done, later], intentIdentifiers: []),
                UNNotificationCategory(identifier: groupCategory, actions: [], intentIdentifiers: [])]
    }

    /// The request for one alert. Time-sensitive, so that a Focus or the scheduled summary
    /// does not hold it when iOS allows that for the app; never critical (no entitlement).
    static func request(_ kind: RideAlertKind, for stops: [RideStop], radius: Double) -> UNNotificationRequest {
        let message = RideAlertGate.message(kind, for: stops, radius: radius)
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default
        content.threadIdentifier = thread
        content.interruptionLevel = .timeSensitive
        content.relevanceScore = kind == .leaving ? 1 : 0.8
        if stops.count == 1 {
            content.categoryIdentifier = singleCategory
            content.userInfo = [stopKey: stops[0].id]
        } else {
            content.categoryIdentifier = groupCategory
        }
        return UNNotificationRequest(identifier: "\(prefix)\(kind.rawValue)-\(UUID().uuidString)",
                                     content: content, trigger: nil)
    }

    /// How a trip alert shows while the app is in front: as it would outside, with a haptic
    /// the caller plays. Nil for a notification that is not a trip alert.
    static func presentation(for identifier: String) -> UNNotificationPresentationOptions? {
        identifier.hasPrefix(prefix) ? [.banner, .list, .sound] : nil
    }

    /// The haptic of an alert that fires with the app in front.
    @MainActor static func foregroundHaptic() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

/// The owner's answer to a trip alert, in values that cross from the delegate.
struct RideNotificationReply: Equatable, Sendable {
    enum Action: Equatable, Sendable { case done, later, open }
    let action: Action
    /// Only a single-stop alert names its stop; an answer without one changes nothing.
    let stop: String?

    init(action: Action, stop: String?) { self.action = action; self.stop = stop }

    /// Nil for a notification that is not a trip alert, and for a dismissal.
    init?(identifier: String, action: String, userInfo: [String: String]) {
        guard identifier.hasPrefix(RideNotifications.prefix) else { return nil }
        switch action {
        case RideNotifications.doneAction: self.action = .done
        case RideNotifications.laterAction: self.action = .later
        case UNNotificationDefaultActionIdentifier: self.action = .open
        default: return nil
        }
        stop = userInfo[RideNotifications.stopKey]
    }
}

/// The trip alerts' own state beside `ride-state.json`: the follow-up switches and what each
/// stop was told after its approach (`Documents/ride-alerts.json`), the session's track,
/// and whether the options sheet is open (here, so a fold keeps it open).
@MainActor final class RideAlerts: ObservableObject {
    @Published var switches = RideAlertSwitches() { didSet { if switches != oldValue { persist() } } }
    @Published var optionsShown = false
    @Published private(set) var records: [String: RideAlertRecord] = [:]
    /// The session's memory for the gate; emptied when a trip starts.
    var track = RideAlertTrack()
    /// A trip alert was opened: whoever shows the tabs brings Trips to the front.
    let opened = PassthroughSubject<Void, Never>()
    private(set) var error: String?
    private let url: URL

    private struct Saved: Codable {
        var switches = RideAlertSwitches()
        var stops: [String: RideAlertRecord] = [:]
    }

    init(directory: URL) {
        url = directory.appendingPathComponent("ride-alerts.json")
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: data)
            switches = saved.switches; records = saved.stops
        } catch { self.error = "Alert options could not be read: \(error.localizedDescription)" }
    }

    /// An alert of `kind` was handed to iOS for `stops`, at `distances` (metres, same order).
    func sent(_ kind: RideAlertKind, stops: [String], distances: [Double]) {
        for (id, distance) in zip(stops, distances) {
            switch kind {
            case .approach: records[id] = RideAlertRecord(approachDistance: distance)
            case .arrival: records[id, default: RideAlertRecord()].arrival = true
            case .leaving: records[id, default: RideAlertRecord()].leaving = true
            }
        }
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Saved(switches: switches, stops: records)).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = "Alert options could not be saved: \(error.localizedDescription)" }
    }
}
#endif
