#if DEBUG
import CoreLocation
import Foundation

/// The three alerts a pending stop can give, each at most once until the owner sets the
/// stop To go again or moves it to another day.
enum RideAlertKind: String, Codable, CaseIterable, Sendable {
    /// Within the chosen radius. `RideSavedState.notified` means this one was sent.
    case approach
    /// Within `RideAlertGate.arrivalDistance`, after an approach sent from farther away.
    case arrival
    /// Beyond `RideAlertGate.leavingDistance` for `leavingDwell` seconds after a fix within
    /// the radius in this session, the stop still To go.
    case leaving
}

/// What one stop has been told since its approach alert (`Documents/ride-alerts.json`).
/// An approach alert writes a new record, so whatever clears `notified` (To go, another
/// day) starts the stop's follow-ups afresh without anyone else touching this.
struct RideAlertRecord: Codable, Equatable {
    /// Metres from the stop when the approach alert was sent; nil when an older build sent it.
    var approachDistance: Double?
    var arrival = false
    var leaving = false
}

/// The owner's choice of the follow-up alerts; the approach alert is always on.
struct RideAlertSwitches: Codable, Equatable {
    var arrival = true
    var leaving = true
}

/// What the gate remembers within one session and never saves: the stops a fix has come
/// within the radius of, and since when (a fix's time) each has been beyond the leaving
/// distance without a break.
struct RideAlertTrack: Equatable {
    var near: Set<String> = []
    var beyondSince: [String: Date] = [:]
}

/// The rules of a trip's proximity alerts, with no state of their own: which fix counts,
/// which stops are due for which alert, and what the alert says. `RideModel` holds the
/// state and sends.
enum RideAlertGate {
    /// Reported error, in metres, above which a fix is not used.
    static let worstAccuracy: CLLocationAccuracy = 20
    /// Seconds from now, either way, beyond which a fix is not used.
    static let oldestFix: TimeInterval = 15
    /// The closest an arrival alert asks for: a usable fix may be this far off.
    static let nearestArrival: Double = 20
    /// Seconds a stop must stay beyond the leaving distance, fix after fix, before Leaving.
    static let leavingDwell: TimeInterval = 20

    static func usable(_ location: CLLocation, now: Date) -> Bool {
        (0...worstAccuracy).contains(location.horizontalAccuracy)
            && abs(location.timestamp.timeIntervalSince(now)) <= oldestFix
    }

    /// Reported error, in metres, above which a fix proves nothing about any radius offered.
    static let roughestAccuracy: CLLocationAccuracy = 250

    /// The stops a fix too rough for `usable` still proves to be within `radius`: fresh, and
    /// the stop within the radius even from the far side of the fix's reported error
    /// (distance + error <= radius). Only the approach alert rests on this; the arrival and
    /// leaving alerts and the distance shown wait for a usable fix. A phone in a pocket
    /// often reports 30 to 60 m for minutes on end, and a walk through a 100 m radius on
    /// such fixes alone would otherwise pass without a word.
    static func certainlyWithin(_ stops: [RideStop], at location: CLLocation, radius: Double, now: Date,
                                notified: Set<String>, eligible: (RideStop) -> Bool) -> [RideStop] {
        let error = location.horizontalAccuracy
        guard error > worstAccuracy, error <= roughestAccuracy, error < radius,
              abs(location.timestamp.timeIntervalSince(now)) <= oldestFix else { return [] }
        return stops.filter {
            !$0.isReference && !notified.contains($0.id) && eligible($0)
                && $0.distance(from: location) + error <= radius
        }
    }

    /// The session's track after such a rough fix. A stop it proves within the radius is
    /// near, and no longer left behind; a stop it cannot prove beyond the leaving distance
    /// (distance - error) may have been come back to, so its wait to be told "Leaving"
    /// starts again. A stale fix, one with no error reported, or one rougher than
    /// `roughestAccuracy` says nothing: it could put the wait off for as long as it repeats.
    static func track(_ track: RideAlertTrack, afterRough location: CLLocation, stops: [RideStop],
                      radius: Double, now: Date) -> RideAlertTrack {
        let error = location.horizontalAccuracy
        guard error > worstAccuracy, error <= roughestAccuracy,
              abs(location.timestamp.timeIntervalSince(now)) <= oldestFix else { return track }
        var track = track
        let leaving = leavingDistance(radius: radius)
        for stop in stops where !stop.isReference {
            let distance = stop.distance(from: location)
            if distance + error <= radius { track.near.insert(stop.id) }
            if distance - error <= leaving { track.beyondSince[stop.id] = nil }
        }
        return track
    }

    /// A third of the radius, never under 20 m: 20 m for 20 and 50, 33 m for 100, 67 m for 200,
    /// 100 m for 300 and 167 m for 500.
    static func arrivalDistance(radius: Double) -> Double { max(nearestArrival, radius / 3) }
    /// The radius and a margin two worst-case fixes cannot make up between them (40 m), or a
    /// quarter of the radius when that is more: 60, 90, 140, 250, 375 and 625 m.
    static func leavingDistance(radius: Double) -> Double { radius + max(2 * worstAccuracy, radius / 4) }

    /// The stops within `radius` of the fix among those `eligible` (the caller's own
    /// rules: the day, the progress, what was already alerted or is being sent).
    static func due(_ stops: [RideStop], at location: CLLocation, radius: Double,
                    eligible: (RideStop) -> Bool) -> [RideStop] {
        stops.filter { !$0.isReference && eligible($0) && $0.distance(from: location) <= radius }
    }

    struct Decision {
        var approach: [RideStop] = []
        var arrival: [RideStop] = []
        var leaving: [RideStop] = []
        var track: RideAlertTrack
        subscript(kind: RideAlertKind) -> [RideStop] {
            switch kind {
            case .approach: approach
            case .arrival: arrival
            case .leaving: leaving
            }
        }
    }

    /// Which of the `eligible` stops (the day and the progress: the caller's rules) are due
    /// for which alert at this fix, and the session's track after it. `notified` is the
    /// stops whose approach alert was sent; `records` what each was told after that.
    static func decide(_ stops: [RideStop], at location: CLLocation, radius: Double,
                       switches: RideAlertSwitches, notified: Set<String>,
                       records: [String: RideAlertRecord], track: RideAlertTrack,
                       eligible: (RideStop) -> Bool) -> Decision {
        var decision = Decision(track: track)
        let arrival = arrivalDistance(radius: radius), leaving = leavingDistance(radius: radius)
        for stop in stops where !stop.isReference {
            let distance = stop.distance(from: location), id = stop.id
            if distance <= radius { decision.track.near.insert(id) }
            if distance > leaving {
                if decision.track.beyondSince[id] == nil { decision.track.beyondSince[id] = location.timestamp }
            } else {
                decision.track.beyondSince[id] = nil
            }
            guard eligible(stop) else { continue }
            guard notified.contains(id) else {
                if distance <= radius { decision.approach.append(stop) }
                continue
            }
            let record = records[id] ?? RideAlertRecord()
            if switches.arrival, !record.arrival, distance <= arrival,
               (record.approachDistance ?? .infinity) > arrival {
                decision.arrival.append(stop)
            }
            if switches.leaving, !record.leaving, decision.track.near.contains(id),
               let since = decision.track.beyondSince[id],
               location.timestamp.timeIntervalSince(since) >= leavingDwell {
                decision.leaving.append(stop)
            }
        }
        return decision
    }

    static func message(for stops: [RideStop], radius: Double) -> (title: String, body: String) {
        message(.approach, for: stops, radius: radius)
    }

    /// What an alert says: facts about distance and state, and what the owner can do.
    static func message(_ kind: RideAlertKind, for stops: [RideStop], radius: Double) -> (title: String, body: String) {
        let names = stops.map(\.name).joined(separator: " · ")
        switch kind {
        case .approach:
            return stops.count == 1
                ? ("Nearby: \(stops[0].name)", "Within \(Int(radius)) m. Open Trips for access notes.")
                : ("\(stops.count) trip stops nearby", names)
        case .arrival:
            let metres = Int(arrivalDistance(radius: radius).rounded())
            return stops.count == 1
                ? ("At \(stops[0].name)", "Within \(metres) m of the pin. Still To go.")
                : ("At \(stops.count) trip stops", "Within \(metres) m: \(names). Still To go.")
        case .leaving:
            let metres = Int(leavingDistance(radius: radius).rounded())
            return stops.count == 1
                ? ("Leaving \(stops[0].name) — still To go", "Over \(metres) m away. Mark it Done, or Later to come back.")
                : ("Leaving \(stops.count) stops — still To go",
                   "Over \(metres) m away: \(names). Open Trips to mark them Done or Later.")
        }
    }
}
#endif
