#if DEBUG
import Foundation

/// The facts of a trip log (`RideLog.swift` gives the schema): the sessions, what happened
/// at each stop, and the GPS. A pure function of the log's lines, so it is tested from
/// made-up logs and mirrored by `apple/Tools/ride-log.py`. It says what the log shows and
/// nothing else: a stop marked Done is the owner's tap, never a visit, and when the log
/// cannot tell why a stop had no alert, the reason says so.
struct RideLogSummary: Equatable, Sendable {
    struct Session: Equatable, Sendable {
        var day: String?
        var radius: Double?
        var start: Date
        var end: Date
        /// Nil when the log has no Stop for it (the app was quit, or it still runs).
        var stop: Date?
        var stopReason: String?
        var batteryStart: Int?
        var batteryEnd: Int?
        var notifications: Bool?
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }
    struct Alert: Equatable, Sendable {
        var time: Date
        var distance: Double?
        /// "approach" (an `alert` line), "arrival" or "leaving" (a `followUp` line).
        var kind = "approach"
    }
    struct Approach: Equatable, Sendable {
        var closest: Double?
        var rejectedNear = 0
        var rejectedMin: Double?
        var rejectedMax: Double?
    }
    struct Mark: Equatable, Sendable {
        var time: Date
        /// "done", "later" or "pending".
        var to: String
        var distance: Double?
        var running: Bool
        var day: String?
        var sessionDay: String?
        var radius: Double?
        var hadFix = false
        var alertFailed = false
        var approach: Approach?
        /// The owner tapped it on an alert (`alertAnswered`), not in the list.
        var fromAlert = false
    }
    struct Stop: Equatable, Sendable, Identifiable {
        var id: String
        var order: Int?
        var name: String
        var day: String?
        var alerts: [Alert] = []
        var marks: [Mark] = []
        var closest: Double?
        var closestAt: Date?
        /// Why a stop last marked Done had no alert of any kind in the lines read; nil otherwise.
        var reason: String?
        /// For each alert kind sent more than once without a To go between, the most sends.
        var repeats: [String: Int] = [:]
        var lastMark: Mark? { marks.last }

        /// "Approach 09:05 at 78 m · Arrival 09:06 at 21 m · Done 09:07 at 12 m, from the alert
        /// · closest accepted fix 8 m"
        func facts(time: (Date) -> String) -> String {
            var parts = alerts.map { alert in
                "\(alert.kind.prefix(1).uppercased() + alert.kind.dropFirst()) \(time(alert.time))"
                    + (alert.distance.map { " at \(RideLogSummary.metres($0))" } ?? "")
            }
            if let mark = lastMark {
                let label = ["done": "Done", "later": "Later", "pending": "To go"][mark.to] ?? mark.to
                parts.append("\(label) \(time(mark.time))" + (mark.distance.map { " at \(RideLogSummary.metres($0))" } ?? "")
                             + (mark.fromAlert ? ", from the alert" : ""))
            }
            if let closest { parts.append("closest accepted fix \(RideLogSummary.metres(closest))") }
            return parts.joined(separator: " · ")
        }
    }

    var sessions: [Session] = []
    var stops: [Stop] = []
    /// The longest time in a trip with no accepted fix that the log can show (gaps under
    /// 30 s between fixes are not written).
    var longestGap: TimeInterval?
    var rejected = 0
    var gpsErrors = 0
    var alerts = 0
    /// Share of the trips' time with the app in the background, 0...1.
    var backgroundShare: Double?
    /// Lines that did not parse, such as a line torn by a crash.
    var unreadable = 0

    var repeated: [Stop] { stops.filter { !$0.repeats.isEmpty } }

    /// "3 alerts, none repeated" or "3 alerts; repeated: stop 1 approach ×2"
    var alertLine: String {
        let count = "\(alerts) \(alerts == 1 ? "alert" : "alerts")"
        if repeated.isEmpty { return alerts == 0 ? count : count + ", none repeated" }
        let which = repeated.flatMap { stop in
            stop.repeats.keys.sorted().map { "stop \(stop.order.map(String.init) ?? stop.name) \($0) ×\(stop.repeats[$0]!)" }
        }
        return count + "; repeated: " + which.joined(separator: ", ")
    }
    var doneWithoutAlert: [Stop] { stops.filter { $0.reason != nil } }

    // MARK: reading

    /// - Parameters:
    ///   - radius: the alert radius when the log does not give the trip's own.
    ///   - day: only lines written on this local date (`yyyy-MM-dd`), or all when nil.
    static func make(lines: [String], radius: Double, day: String? = nil) -> RideLogSummary {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var summary = RideLogSummary()
        var stops: [String: Stop] = [:]
        var open: Int?
        var openDay: String?, openRadius: Double?, openHadFix = false
        var openFailed: Set<String> = []
        var background = false, backgroundSince: Date?
        var backgroundTotal: TimeInterval = 0, sessionTotal: TimeInterval = 0
        var lastTime: Date?
        /// Per stop and alert kind, sends since the last To go.
        var runs: [String: [String: Int]] = [:]
        var answered: [String: String] = [:]

        func stopEntry(_ id: String, _ fields: [String: Any]) -> Stop {
            var stop = stops[id] ?? Stop(id: id, name: "")
            if let n = fields["n"] as? Int { stop.order = n }
            if let name = fields["name"] as? String, !name.isEmpty { stop.name = name }
            if let day = fields["day"] as? String { stop.day = day }
            return stop
        }
        func gap(_ value: Double?) {
            guard let value else { return }
            summary.longestGap = max(summary.longestGap ?? 0, value)
        }
        func close(at end: Date, stopped: Bool, reason: String?) {
            guard let index = open else { return }
            summary.sessions[index].end = end
            if stopped { summary.sessions[index].stop = end; summary.sessions[index].stopReason = reason }
            if !openHadFix { gap(summary.sessions[index].duration) }
            if background, let since = backgroundSince { backgroundTotal += max(0, end.timeIntervalSince(since)) }
            sessionTotal += summary.sessions[index].duration
            open = nil; openDay = nil; openRadius = nil; openHadFix = false; openFailed = []
            background = false; backgroundSince = nil
        }

        for text in lines {
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let stamp = object["t"] as? String, let time = parser.date(from: stamp),
                  let event = object["e"] as? String else { summary.unreadable += 1; continue }
            if let day, !stamp.hasPrefix(day) { continue }
            switch event {
            case "logOpened":
                // A rotation in the middle of a trip continues it.
                if object["rotated"] as? Bool != true, let last = lastTime { close(at: last, stopped: false, reason: nil) }
            case "sessionContinued":
                // Restated after a rotation; it opens the trip only when its start is not in the lines read.
                guard open == nil else { break }
                let started = (object["started"] as? String).flatMap(parser.date(from:)) ?? time
                openDay = object["day"] as? String; openRadius = double(object["radius"])
                openHadFix = object["hadFix"] as? Bool ?? false
                summary.sessions.append(Session(day: openDay, radius: openRadius, start: started, end: time,
                                                batteryStart: object["batteryStart"] as? Int))
                open = summary.sessions.count - 1
                background = (object["app"] as? String) == "background"
                backgroundSince = background ? time : nil
            case "sessionStarted":
                if let last = lastTime { close(at: last, stopped: false, reason: nil) }
                openDay = object["day"] as? String; openRadius = double(object["radius"])
                summary.sessions.append(Session(day: openDay, radius: openRadius, start: time, end: time,
                                                notifications: object["notifications"] as? Bool))
                open = summary.sessions.count - 1
                background = (object["app"] as? String) == "background"
                backgroundSince = background ? time : nil
            case "plan":
                for item in object["stops"] as? [[String: Any]] ?? [] {
                    guard let id = item["id"] as? String else { continue }
                    stops[id] = stopEntry(id, item)
                }
            case "battery":
                guard let index = open, let level = object["level"] as? Int else { break }
                switch object["why"] as? String {
                case "start": summary.sessions[index].batteryStart = level
                default: summary.sessions[index].batteryEnd = level
                }
            case "fix":
                if open != nil { openHadFix = true }
                gap(double(object["gap"])); gap(double(object["since"]))
            case "rejectEnd":
                summary.rejected += object["n"] as? Int ?? 0
            case "gpsFailed":
                summary.gpsErrors += 1
            case "alert", "followUp":
                let kind = event == "alert" ? "approach" : object["kind"] as? String ?? "follow-up"
                let ids = object["stops"] as? [String] ?? []
                let names = object["names"] as? [String] ?? []
                let distances = object["dist"] as? [Any] ?? []
                summary.alerts += 1
                for (index, id) in ids.enumerated() {
                    var stop = stopEntry(id, [:])
                    if stop.name.isEmpty, index < names.count { stop.name = names[index] }
                    stop.alerts.append(Alert(time: time, distance: index < distances.count ? double(distances[index]) : nil,
                                             kind: kind))
                    let sent = (runs[id]?[kind] ?? 0) + 1
                    runs[id, default: [:]][kind] = sent
                    if sent > 1 { stop.repeats[kind] = max(stop.repeats[kind] ?? 0, sent) }
                    stops[id] = stop
                }
            case "alertAnswered":
                if let id = object["stop"] as? String, let to = object["to"] as? String { answered[id] = to }
            case "alertFailed":
                for id in object["stops"] as? [String] ?? [] { openFailed.insert(id) }
            case "progress":
                guard let id = object["stop"] as? String else { break }
                var stop = stopEntry(id, object)
                let running = (object["running"] as? Bool ?? false) && open != nil
                let to = object["to"] as? String ?? ""
                if to == "pending" { runs[id] = nil }
                let fromAlert = answered.removeValue(forKey: id) == to
                stop.marks.append(Mark(time: time, to: object["to"] as? String ?? "", distance: double(object["dist"]),
                                       running: running, day: object["day"] as? String ?? stop.day,
                                       sessionDay: running ? openDay : nil, radius: openRadius,
                                       hadFix: running && openHadFix,
                                       alertFailed: running && openFailed.contains(id), fromAlert: fromAlert))
                stops[id] = stop
            case "approach":
                guard let id = object["stop"] as? String else { break }
                var stop = stopEntry(id, object)
                if let closest = double(object["closest"]), closest < (stop.closest ?? .infinity) {
                    stop.closest = closest
                    stop.closestAt = (object["at"] as? String).flatMap(parser.date(from:))
                }
                if object["why"] as? String == "progress", var mark = stop.marks.last, mark.approach == nil, mark.running {
                    mark.approach = Approach(closest: double(object["closest"]), rejectedNear: object["rejNear"] as? Int ?? 0,
                                             rejectedMin: double(object["rejAccMin"]), rejectedMax: double(object["rejAccMax"]))
                    stop.marks[stop.marks.count - 1] = mark
                }
                stops[id] = stop
            case "dayAssigned":
                if let id = object["stop"] as? String { stops[id] = stopEntry(id, object) }
            case "app":
                guard open != nil else { break }
                let toBackground = (object["state"] as? String) == "background"
                if toBackground, !background { background = true; backgroundSince = time }
                if !toBackground, background, let since = backgroundSince {
                    backgroundTotal += max(0, time.timeIntervalSince(since)); background = false; backgroundSince = nil
                }
            case "sessionStopped":
                gap(double(object["lastFix"]))
                close(at: time, stopped: true, reason: object["reason"] as? String)
            default: break
            }
            lastTime = time
            if let index = open { summary.sessions[index].end = time }
        }
        if let last = lastTime { close(at: last, stopped: false, reason: nil) }
        if sessionTotal > 0 { summary.backgroundShare = min(1, backgroundTotal / sessionTotal) }

        summary.stops = stops.values.map { stop in
            var stop = stop
            if let mark = stop.lastMark, mark.to == "done", stop.alerts.isEmpty {
                stop.reason = reason(for: mark, stop: stop, radius: radius)
            }
            return stop
        }.sorted { ($0.order ?? .max, $0.id) < ($1.order ?? .max, $1.id) }
        return summary
    }

    /// One plain reason, from what the log shows, for a stop marked Done with no alert.
    static func reason(for mark: Mark, stop: Stop, radius fallback: Double) -> String {
        let radius = mark.radius ?? fallback
        guard mark.running else { return "No trip was running when it was marked Done." }
        if let day = mark.day, let running = mark.sessionDay, day != running {
            return "It was planned for \(day); the trip running was for \(running)."
        }
        guard mark.hadFix, let approach = mark.approach, let closest = approach.closest else {
            return mark.hadFix ? "The log does not say." : "It was marked Done before the trip had an accepted fix."
        }
        if closest > radius, approach.rejectedNear > 0 {
            let range = accuracyRange(approach.rejectedMin, approach.rejectedMax)
            return "\(approach.rejectedNear) fixes within \(metres(radius)) of it were rejected for accuracy"
                + "\(range); the closest accepted fix was \(metres(closest))."
        }
        if closest > radius {
            return "The closest accepted fix was \(metres(closest)) from it; the alert radius was \(metres(radius))."
        }
        if mark.alertFailed { return "An alert for it was not delivered: iOS refused it or notifications were off." }
        return "The log does not say."
    }

    static func metres(_ value: Double) -> String {
        value >= 1000 ? String(format: "%.1f km", locale: Locale(identifier: "en_US_POSIX"), value / 1000)
                      : "\(Int(value.rounded())) m"
    }
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) s" }
        if total < 3600 { return total % 60 == 0 ? "\(total / 60) min" : "\(total / 60) min \(total % 60) s" }
        return "\(total / 3600) h \(total % 3600 / 60) min"
    }
    private static func accuracyRange(_ low: Double?, _ high: Double?) -> String {
        guard let low, let high else { return "" }
        return low == high ? " (reported ±\(Int(low.rounded())) m)" : " (reported ±\(Int(low.rounded()))–\(Int(high.rounded())) m)"
    }
    private static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}
#endif
