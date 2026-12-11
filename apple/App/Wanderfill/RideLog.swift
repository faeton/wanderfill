#if DEBUG
import CoreLocation
import Foundation
import UIKit

// The trip log: `Documents/ride-log.jsonl`, one JSON object per line, appended while the app
// runs. It answers, after a day in the field, why a stop did or did not get an alert. It is a
// diagnostic of the trial, never evidence of a visit; it stays on the phone unless the owner
// shares it. Read on the Mac with `apple/Tools/ride-log.py`.
//
// Schema, version 1. Every line has `t` (the local time of the event, ISO 8601 with
// milliseconds and the zone offset) and `e` (its name), then the fields below. Distances and
// accuracies are metres, durations seconds, coordinates degrees. A field that is not known is
// left out, never written as null. Readers skip a line they cannot parse (a torn last line).
//
//   logOpened     v (schema version), app (build), os, rotated (true in a file begun by
//                 rotation). The first line of every file, and on every launch.
//   sessionStarted day, radius, pending (stops to go), notifications (enabled at start), app
//                 ("foreground" or "background")
//   plan          stops: [{id, n (stop number), name, day, state ("pending", "done",
//                 "later"), lat, lon (its first place)}], every alerting stop of the plan
//   battery       why ("start", "stop", "interval", "lowPower"), level (percent, absent when
//                 unknown), state ("unplugged", "charging", "full", "unknown"), lowPower
//   fix           lat, lon, acc, age (event time minus fix time), spd (when known), why:
//                 "first" (with since: seconds from Start), "gap" (with gap: seconds since the
//                 previous accepted fix, 30 or more), "interval" (15 s since the last written
//                 fix), "moved" (25 m from it), "alert" (the fix the next alert came from).
//                 Accepted fixes in between are not written.
//   rejectStart   acc, age, lat, lon (when acc is not negative): a run of rejected fixes begins
//   rejectEnd     n (fixes in the run), accMin, accMax, secs (the run's length), ended ("fix",
//                 "stop", "error")
//   gpsFailed     error
//   alert         stops [ids], names, dist [metres, in the order of stops], acc
//   alertFailed   stops, names
//   progress      stop, n, name, day, to ("pending", "done", "later"), dist, acc (when a fix
//                 was held), running (whether a trip was running)
//   approach      stop, n, name, why ("progress": its state changed; "stop": the trip stopped
//                 while it was pending), closest, at (time of the closest accepted fix in this
//                 trip, absent when no fix came), acc, rejNear (rejected fixes that claimed to
//                 be within the radius of it), rejAccMin, rejAccMax
//   dayAssigned   stop, n, name, day
//   imported      places, stops
//   app           state ("background", "foreground")
//   followUp      kind ("arrival", "leaving"), stops [ids], names, dist [metres, in the order
//                 of stops], acc: an alert after the approach alert (`alert` is the approach)
//   alertAnswered stop, n, name, day, to ("done", "later"): the owner answered an alert with
//                 Done or Later; the `progress` line it caused follows
//   replanned     added, changed, gone [stop ids], regrouped [ids of stops regrouped]: a
//                 revised KML was merged into the trip
//   sessionContinued day, radius, started (when the trip began), app, hadFix (whether it had
//                 an accepted fix), batteryStart (percent): written after a rotation in the
//                 middle of a trip, followed by a `plan` line, so the newer file alone reads
//                 as the same trip. A `logOpened` with rotated true does not end a trip.
//   sessionStopped reason, lastFix (seconds since the last accepted fix), rejected (in this trip)
//
// Accepted fixes are sampled as `fix` says; rejected ones are summed into runs. The file turns
// into `ride-log.1.jsonl` at about 5 MB, and one old file is kept.

/// One alerting stop as the log needs it.
struct RideLogStop {
    let id: String
    let order: Int
    let name: String
    let day: String
    let places: [CLLocation]
    let progress: RideProgress
    func distance(from location: CLLocation) -> Double {
        places.map { location.distance(from: $0) }.min() ?? .infinity
    }
}

/// What the log is told by the app, beyond the events: the plan's stops and their days.
struct RideLogContext {
    var stops: [RideLogStop] = []
    var notificationsEnabled = false
    var radius: Double = 100
}

/// The phone's battery, power mode and app state, injected so tests need no device.
@MainActor protocol RideLogDevice: AnyObject {
    var batteryMonitoring: Bool { get set }
    /// Percent, nil when unknown.
    var batteryLevel: Int? { get }
    var batteryState: String { get }
    var lowPower: Bool { get }
    var inBackground: Bool { get }
}

@MainActor final class SystemRideLogDevice: RideLogDevice {
    var batteryMonitoring: Bool {
        get { UIDevice.current.isBatteryMonitoringEnabled }
        set { UIDevice.current.isBatteryMonitoringEnabled = newValue }
    }
    var batteryLevel: Int? {
        let level = UIDevice.current.batteryLevel
        return level < 0 ? nil : Int((level * 100).rounded())
    }
    var batteryState: String {
        switch UIDevice.current.batteryState {
        case .unplugged: "unplugged"
        case .charging: "charging"
        case .full: "full"
        default: "unknown"
        }
    }
    var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    var inBackground: Bool { UIApplication.shared.applicationState == .background }
}

/// Appends what happens in a trip to `ride-log.jsonl`, and keeps the closest approach to
/// every stop while a trip runs. Writes go straight to the file (a `write` per line, into
/// the kernel's cache), so a crash or a force-quit loses at most a line being written.
@MainActor final class RideLog: ObservableObject, RideEventSink {
    static let version = 1
    static let fileName = "ride-log.jsonl"
    static let oldFileName = "ride-log.1.jsonl"
    /// About 5 MB: at a written fix every 15 s, several long days.
    static let rotateAt = 5_000_000
    static let writeEvery: TimeInterval = 15
    static let writeMoved: Double = 25
    static let gapSeconds: TimeInterval = 30
    static let batteryEvery: TimeInterval = 15 * 60

    /// Today's summary for the screen; refreshed off the main thread.
    @Published private(set) var summary: RideLogSummary?
    /// The Clear log confirmation, here so that a fold keeps it.
    @Published var clearAsked = false
    @Published private(set) var writeError: String?

    let directory: URL
    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }
    var oldFileURL: URL { directory.appendingPathComponent(Self.oldFileName) }
    var files: [URL] { [oldFileURL, fileURL].filter { FileManager.default.fileExists(atPath: $0.path) } }

    private let context: @MainActor () -> RideLogContext
    private let device: any RideLogDevice
    private let now: () -> Date
    private let rotateBytes: Int
    private let stamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()
    private var handle: FileHandle?
    private var bytes = 0

    private struct Session { let day: String; let radius: Double; let started: Date }
    private struct Approach {
        var closest: Double?, at: Date?, accuracy: Double?
        var rejected = 0, rejectedMin: Double?, rejectedMax: Double?
    }
    private struct Rejection { let started: Date; var last: Date; var count: Int; var min: Double; var max: Double }
    private var session: Session?
    private var tracked: [RideLogStop] = []
    private var approach: [String: Approach] = [:]
    private var lastWritten: (time: Date, location: CLLocation)?
    private var lastAccepted: (time: Date, location: CLLocation, age: TimeInterval, written: Bool)?
    private var rejection: Rejection?
    private var rejectedInSession = 0
    private var lastBattery: Date?
    private var batteryAtStart: Int?
    private var rotating = false
    /// The plan line's `stops` array as written at Start, restated after a rotation.
    private var planStops = "[]"
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var refreshing = false, refreshAgain = false

    init(directory: URL, device: (any RideLogDevice)? = nil, now: @escaping () -> Date = Date.init,
         rotateBytes: Int = RideLog.rotateAt, observeApp: Bool = true,
         context: @escaping @MainActor () -> RideLogContext) {
        self.directory = directory; self.context = context; self.now = now; self.rotateBytes = rotateBytes
        self.device = device ?? SystemRideLogDevice()
        open(rotated: false)
        if observeApp { observe() }
    }

    // MARK: events

    func record(_ event: RideEvent, at time: Date) {
        switch event {
        case let .sessionStarted(day, radius, pending): started(day: day, radius: radius, pending: pending, at: time)
        case let .sessionStopped(reason): stopped(reason: reason, at: time)
        case let .fixAccepted(location): accepted(location, at: time)
        case let .fixRejected(accuracy, age, coordinate): rejected(accuracy: accuracy, age: age, coordinate: coordinate, at: time)
        case let .gpsFailed(message):
            endRejection(at: time, ended: "error")
            var line = start("gpsFailed", time); line.add("error", message); write(line)
        case let .alertSent(stops, distances, accuracy):
            if let fix = lastAccepted, !fix.written { writeFix(fix.location, age: fix.age, why: "alert", at: fix.time) }
            var line = start("alert", time)
            line.add("stops", stops); line.add("names", stops.map(name)); line.add("dist", distances, digits: 1)
            line.add("acc", accuracy, digits: 1); write(line); refresh()
        case let .alertFailed(stops):
            var line = start("alertFailed", time); line.add("stops", stops); line.add("names", stops.map(name))
            write(line); refresh()
        case let .progressChanged(stop, to, distance, accuracy): progress(stop, to: to, distance: distance, accuracy: accuracy, at: time)
        case let .dayAssigned(stop, day):
            var line = start("dayAssigned", time); describe(&line, stop); line.add("day", day); write(line)
        case let .imported(places, stops):
            var line = start("imported", time); line.add("places", places); line.add("stops", stops); write(line); refresh()
        case let .followUpSent(kind, stops, distances, accuracy):
            if let fix = lastAccepted, !fix.written { writeFix(fix.location, age: fix.age, why: "alert", at: fix.time) }
            var line = start("followUp", time); line.add("kind", kind.rawValue)
            line.add("stops", stops); line.add("names", stops.map(name)); line.add("dist", distances, digits: 1)
            line.add("acc", accuracy, digits: 1); write(line); refresh()
        case let .alertAnswered(stop, to):
            var line = start("alertAnswered", time); describe(&line, stop); line.add("to", Self.state(to)); write(line)
        case let .replanned(added, changed, gone, regrouped):
            var line = start("replanned", time); line.add("added", added); line.add("changed", changed)
            line.add("gone", gone); line.add("regrouped", regrouped.keys.sorted()); write(line); refresh()
        }
        if session != nil, let last = lastBattery, time.timeIntervalSince(last) >= Self.batteryEvery {
            battery("interval", at: time)
        }
    }

    /// Writes what the app saw, outside the model: background, foreground, power mode.
    func appMoved(toBackground: Bool) {
        var line = start("app", now()); line.add("state", toBackground ? "background" : "foreground"); write(line)
    }

    private func started(day: String, radius: Double, pending: Int, at time: Date) {
        if session != nil { stopped(reason: "restarted", at: time) }
        let plan = context()
        session = Session(day: day, radius: radius, started: time)
        tracked = plan.stops
        approach = [:]; lastWritten = nil; lastAccepted = nil; rejection = nil; rejectedInSession = 0
        device.batteryMonitoring = true
        planStops = "[" + plan.stops.map { stop in
            var item = RideLogLine()
            item.add("id", stop.id); item.add("n", stop.order); item.add("name", stop.name); item.add("day", stop.day)
            item.add("state", Self.state(stop.progress))
            if let place = stop.places.first {
                item.add("lat", place.coordinate.latitude, digits: 6); item.add("lon", place.coordinate.longitude, digits: 6)
            }
            return item.object
        }.joined(separator: ",") + "]"
        batteryAtStart = nil
        var line = start("sessionStarted", time)
        line.add("day", day); line.add("radius", radius, digits: 0); line.add("pending", pending)
        line.add("notifications", plan.notificationsEnabled)
        line.add("app", device.inBackground ? "background" : "foreground")
        write(line)
        var stops = start("plan", time)
        stops.addRaw("stops", planStops)
        write(stops)
        battery("start", at: time)
        batteryAtStart = device.batteryLevel
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        refresh()
    }

    private func stopped(reason: String, at time: Date) {
        endRejection(at: time, ended: "stop")
        if let session {
            let pending = Dictionary(context().stops.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for stop in tracked where stop.day == session.day && (pending[stop.id]?.progress ?? stop.progress) == .pending {
                writeApproach(stop, why: "stop", at: time)
            }
            battery("stop", at: time)
        }
        var line = start("sessionStopped", time)
        line.add("reason", reason)
        if let fix = lastAccepted { line.add("lastFix", time.timeIntervalSince(fix.time), digits: 0) }
        line.add("rejected", rejectedInSession)
        write(line)
        session = nil; tracked = []; approach = [:]; lastWritten = nil; lastAccepted = nil; lastBattery = nil
        timer?.invalidate(); timer = nil
        device.batteryMonitoring = false
        refresh()
    }

    private func accepted(_ location: CLLocation, at time: Date) {
        endRejection(at: time, ended: "fix")
        for stop in tracked {
            let distance = stop.distance(from: location)
            var state = approach[stop.id] ?? Approach()
            if state.closest.map({ distance < $0 }) ?? true {
                state.closest = distance; state.at = time; state.accuracy = location.horizontalAccuracy
            }
            approach[stop.id] = state
        }
        let age = time.timeIntervalSince(location.timestamp)
        var why: String?, extra: (String, Double)?
        if let previous = lastAccepted, time.timeIntervalSince(previous.time) >= Self.gapSeconds {
            why = "gap"; extra = ("gap", time.timeIntervalSince(previous.time))
        } else if lastWritten == nil {
            why = "first"
            if let session { extra = ("since", time.timeIntervalSince(session.started)) }
        } else if let written = lastWritten {
            if time.timeIntervalSince(written.time) >= Self.writeEvery { why = "interval" }
            else if location.distance(from: written.location) >= Self.writeMoved { why = "moved" }
        }
        if let why { writeFix(location, age: age, why: why, extra: extra, at: time) }
        lastAccepted = (time, location, age, why != nil)
    }

    private func writeFix(_ location: CLLocation, age: TimeInterval, why: String, extra: (String, Double)? = nil, at time: Date) {
        var line = start("fix", time)
        line.add("lat", location.coordinate.latitude, digits: 6); line.add("lon", location.coordinate.longitude, digits: 6)
        line.add("acc", location.horizontalAccuracy, digits: 1); line.add("age", age, digits: 1)
        if location.speed >= 0 { line.add("spd", location.speed, digits: 1) }
        line.add("why", why)
        if let extra { line.add(extra.0, extra.1, digits: 0) }
        write(line)
        lastWritten = (time, location)
    }

    private func rejected(accuracy: Double, age: TimeInterval, coordinate: CLLocationCoordinate2D, at time: Date) {
        rejectedInSession += 1
        if var run = rejection {
            run.count += 1; run.last = time
            if accuracy >= 0 { run.min = min(run.min, accuracy); run.max = max(run.max, accuracy) }
            rejection = run
        } else {
            rejection = Rejection(started: time, last: time, count: 1,
                                  min: accuracy >= 0 ? accuracy : .infinity, max: accuracy >= 0 ? accuracy : -.infinity)
            var line = start("rejectStart", time)
            line.add("acc", accuracy, digits: 1); line.add("age", age, digits: 1)
            if accuracy >= 0, CLLocationCoordinate2DIsValid(coordinate) {
                line.add("lat", coordinate.latitude, digits: 6); line.add("lon", coordinate.longitude, digits: 6)
            }
            write(line)
        }
        guard accuracy >= 0, CLLocationCoordinate2DIsValid(coordinate), let session else { return }
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        for stop in tracked where stop.distance(from: location) <= session.radius {
            var state = approach[stop.id] ?? Approach()
            state.rejected += 1
            state.rejectedMin = min(state.rejectedMin ?? accuracy, accuracy)
            state.rejectedMax = max(state.rejectedMax ?? accuracy, accuracy)
            approach[stop.id] = state
        }
    }

    private func endRejection(at time: Date, ended: String) {
        guard let run = rejection else { return }
        rejection = nil
        var line = start("rejectEnd", time)
        line.add("n", run.count)
        if run.min.isFinite { line.add("accMin", run.min, digits: 1); line.add("accMax", run.max, digits: 1) }
        line.add("secs", time.timeIntervalSince(run.started), digits: 0); line.add("ended", ended)
        write(line)
    }

    private func progress(_ id: String, to progress: RideProgress, distance: Double?, accuracy: Double?, at time: Date) {
        var line = start("progress", time)
        describe(&line, id)
        line.add("to", Self.state(progress))
        line.add("dist", distance, digits: 1); line.add("acc", accuracy, digits: 1)
        line.add("running", session != nil)
        write(line)
        if session != nil, let stop = tracked.first(where: { $0.id == id }) { writeApproach(stop, why: "progress", at: time) }
        refresh()
    }

    private func writeApproach(_ stop: RideLogStop, why: String, at time: Date) {
        let state = approach[stop.id] ?? Approach()
        var line = start("approach", time)
        line.add("stop", stop.id); line.add("n", stop.order); line.add("name", stop.name); line.add("why", why)
        line.add("closest", state.closest, digits: 1)
        if let at = state.at { line.add("at", stamp.string(from: at)) }
        line.add("acc", state.accuracy, digits: 1)
        line.add("rejNear", state.rejected)
        line.add("rejAccMin", state.rejectedMin, digits: 1); line.add("rejAccMax", state.rejectedMax, digits: 1)
        write(line)
    }

    private func battery(_ why: String, at time: Date) {
        var line = start("battery", time)
        line.add("why", why)
        if let level = device.batteryLevel { line.add("level", level) }
        line.add("state", device.batteryState); line.add("lowPower", device.lowPower)
        write(line)
        lastBattery = time
    }

    private func tick() {
        let time = now()
        if session != nil, let last = lastBattery, time.timeIntervalSince(last) >= Self.batteryEvery {
            battery("interval", at: time)
        }
    }

    // MARK: lines and the file

    private func start(_ event: String, _ time: Date) -> RideLogLine {
        var line = RideLogLine(); line.add("t", stamp.string(from: time)); line.add("e", event); return line
    }
    private func name(_ id: String) -> String { stop(id)?.name ?? "" }
    private func stop(_ id: String) -> RideLogStop? {
        tracked.first { $0.id == id } ?? context().stops.first { $0.id == id }
    }
    private func describe(_ line: inout RideLogLine, _ id: String) {
        line.add("stop", id)
        if let stop = stop(id) { line.add("n", stop.order); line.add("name", stop.name); line.add("day", stop.day) }
    }
    static func state(_ progress: RideProgress) -> String {
        switch progress { case .pending: "pending"; case .done: "done"; case .later: "later" }
    }

    private func write(_ line: RideLogLine) {
        let data = Data((line.object + "\n").utf8)
        if bytes + data.count > rotateBytes, bytes > 0, !rotating { rotate() }
        if handle == nil { open(rotated: false) }
        guard let handle else { return }
        do {
            try handle.write(contentsOf: data); bytes += data.count; writeError = nil
        } catch {
            writeError = "The trip log could not be written: \(error.localizedDescription)"
            try? handle.close(); self.handle = nil
        }
    }

    private func open(rotated: Bool) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            }
            let file = try FileHandle(forUpdating: fileURL)
            var end = try file.seekToEnd()
            if end > 0 {
                // A line torn by a crash is closed, so the next one starts clean.
                try file.seek(toOffset: end - 1)
                if try file.read(upToCount: 1) != Data("\n".utf8) {
                    try file.seekToEnd(); try file.write(contentsOf: Data("\n".utf8)); end += 1
                }
            }
            handle = file; bytes = Int(end)
        } catch {
            writeError = "The trip log could not be opened: \(error.localizedDescription)"
            handle = nil; return
        }
        var line = start("logOpened", now())
        line.add("v", Self.version)
        line.add("app", Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")
        line.add("os", ProcessInfo.processInfo.operatingSystemVersionString)
        if rotated { line.add("rotated", true) }
        write(line)
    }

    private func rotate() {
        // The lines that begin the new file never rotate it again, however small the limit.
        rotating = true; defer { rotating = false }
        try? handle?.close(); handle = nil
        try? FileManager.default.removeItem(at: oldFileURL)
        try? FileManager.default.moveItem(at: fileURL, to: oldFileURL)
        bytes = 0
        open(rotated: true)
        guard let session else { return }
        // The old file goes at the next rotation: restate what a reader needs from Start.
        let time = now()
        var line = start("sessionContinued", time)
        line.add("day", session.day); line.add("radius", session.radius, digits: 0)
        line.add("started", stamp.string(from: session.started))
        line.add("app", device.inBackground ? "background" : "foreground")
        line.add("hadFix", lastAccepted != nil)
        if let level = batteryAtStart { line.add("batteryStart", level) }
        write(line)
        var plan = start("plan", time); plan.addRaw("stops", planStops); write(plan)
    }

    /// Removes both files and begins a new one. Not while a trip runs.
    func clear() {
        guard session == nil else { return }
        try? handle?.close(); handle = nil
        try? FileManager.default.removeItem(at: oldFileURL)
        try? FileManager.default.removeItem(at: fileURL)
        bytes = 0
        open(rotated: false)
        refresh()
    }
    var running: Bool { session != nil }

    /// Reads both files, old first. Lines that do not parse are left to the reader.
    /// Each line is decoded by itself: bytes torn in the middle of a character spoil only
    /// their own line, which comes back as text no reader parses.
    nonisolated static func lines(in files: [URL]) -> [String] {
        files.flatMap { url -> [String] in
            guard let data = try? Data(contentsOf: url) else { return [] }
            return data.split(separator: UInt8(ascii: "\n")).map { String(data: Data($0), encoding: .utf8) ?? "\u{FFFD}" }
        }
    }

    /// Recomputes today's summary from the files, off the main thread.
    func refresh() {
        if refreshing { refreshAgain = true; return }
        refreshing = true
        let files = files, radius = context().radius, day = Self.dayKey(now())
        Task.detached(priority: .utility) {
            let summary = RideLogSummary.make(lines: RideLog.lines(in: files), radius: radius, day: day)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.summary = summary; self.refreshing = false
                if self.refreshAgain { self.refreshAgain = false; self.refresh() }
            }
        }
    }

    nonisolated static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current; formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func observe() {
        let center = NotificationCenter.default
        let pairs: [(Notification.Name, @MainActor @Sendable (RideLog) -> Void)] = [
            (UIApplication.didEnterBackgroundNotification, { $0.appMoved(toBackground: true) }),
            (UIApplication.willEnterForegroundNotification, { $0.appMoved(toBackground: false) }),
            (Notification.Name.NSProcessInfoPowerStateDidChange, { log in
                if log.session != nil { log.battery("lowPower", at: log.now()) }
            }),
        ]
        for (name, action) in pairs {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            })
        }
    }
}

/// One JSON object written by hand, so that `t` and `e` come first and numbers keep the
/// digits they were given.
struct RideLogLine {
    private var fields: [String] = []
    var object: String { "{" + fields.joined(separator: ",") + "}" }

    static func quote(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }
    static func number(_ value: Double, digits: Int) -> String? {
        guard value.isFinite else { return nil }
        var text = String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }
    mutating func addRaw(_ key: String, _ json: String) { fields.append(Self.quote(key) + ":" + json) }
    mutating func add(_ key: String, _ value: String) { addRaw(key, Self.quote(value)) }
    mutating func add(_ key: String, _ value: Int) { addRaw(key, String(value)) }
    mutating func add(_ key: String, _ value: Bool) { addRaw(key, value ? "true" : "false") }
    mutating func add(_ key: String, _ value: Double?, digits: Int) {
        if let value, let text = Self.number(value, digits: digits) { addRaw(key, text) }
    }
    mutating func add(_ key: String, _ values: [String]) { addRaw(key, "[" + values.map(Self.quote).joined(separator: ",") + "]") }
    mutating func add(_ key: String, _ values: [Double], digits: Int) {
        addRaw(key, "[" + values.map { Self.number($0, digits: digits) ?? "null" }.joined(separator: ",") + "]")
    }
}

extension RideModel {
    /// The app's trip model with its log attached (`WanderfillApp`).
    static func withTripLog() -> RideModel {
        let model = RideModel()
        model.events = RideLog(directory: model.directory) { [weak model] in model?.logContext ?? RideLogContext() }
        return model
    }
    /// The alerting stops, their days and progress, for the trip log.
    var logContext: RideLogContext {
        RideLogContext(stops: stops.filter { !$0.isReference }.map {
            RideLogStop(id: $0.id, order: $0.order, name: $0.name, day: day(for: $0),
                        places: $0.places.map(\.coordinate.location), progress: progress($0))
        }, notificationsEnabled: notifications.enabled, radius: saved.radius)
    }
}
#endif
