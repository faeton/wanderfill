#if DEBUG
import Combine
import CoreLocation
import Foundation

/// Local route progress, never evidence of a visit and never sent to a profile.
///
/// The trip screen's one model. Its parts live beside it: what is saved
/// (`RideState.swift`), the alert rules (`RideAlertGate.swift`), and what it tells a
/// listener (`RideEvents.swift`). The views read it and hold no state of their own that a
/// change of layout could lose.
@MainActor final class RideModel: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var plan: RidePlan? { didSet { planToken += 1 } }
    /// Counts the plans given: a revised file can move a pin or redraw the route under the
    /// same title and counts, and the map must then be made again from the new one.
    private(set) var planToken = 0
    @Published private(set) var saved = RideSavedState()
    @Published private(set) var running = false
    @Published private(set) var fix: CLLocation?
    @Published private(set) var gpsStatus = "Trip stopped"
    /// Empty means the all-days planning view. Dates are stored, not rolling labels.
    @Published private(set) var selectedDay = ""
    @Published private(set) var activeDay: String?
    @Published var error: String?
    @Published var selectedID: String?
    /// Whether the selected stop's detail is open: here, so a fold keeps it open.
    @Published var detailShown = false
    @Published var preview: RidePlan?
    /// What saving `preview` would change, against the active trip (`RideMerge.swift`).
    @Published private(set) var importDiff: RidePlanDiff?
    /// The preview's "use the file's days": the file's day markers over the owner's.
    @Published private(set) var useFileDays = false
    @Published var cameraRequest = 0
    @Published var showPosition = false
    /// Where the map was looking: a fold makes a new map, which opens here. Not published.
    var mapCamera: RideCamera?
    /// The first stop in view in the list, by id: a fold makes a new list, which opens here.
    var listAnchor: String?
    @Published private(set) var mapRevision = UUID()
    let notifications: ProbeNotifications
    /// The follow-up alerts' switches and history (`RideNotifications.swift`).
    let alerts: RideAlerts
    let directory: URL
    /// Told what happens in a session; nil is a trip nobody records.
    var events: (any RideEventSink)?
    private let manager: any ProbeLocationManaging
    private let now: () -> Date
    private var previewData: Data?
    private var sending: Set<String> = []
    private var loaded = false

    init(directory: URL? = nil,
         manager: any ProbeLocationManaging = CLLocationManager(),
         notifications: ProbeNotifications? = nil, now: @escaping () -> Date = Date.init) {
        self.directory = directory ?? Self.defaultDirectory(); self.manager = manager; self.now = now
        self.notifications = notifications ?? ProbeNotifications()
        alerts = RideAlerts(directory: self.directory)
        super.init()
        manager.delegate = self
        self.notifications.setCategories(RideNotifications.categories)
        self.notifications.presenter = { identifier in
            guard let options = RideNotifications.presentation(for: identifier) else { return nil }
            RideNotifications.foregroundHaptic()
            return options
        }
        self.notifications.responder = { [weak self] identifier, action, info in
            guard let reply = RideNotificationReply(identifier: identifier, action: action, userInfo: info) else { return }
            self?.answer(reply)
        }
    }
    private static func defaultDirectory() -> URL {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-rideUITest"),
           let id = ProcessInfo.processInfo.environment["RIDE_TEST_ID"], let uuid = UUID(uuidString: id) {
            return FileManager.default.temporaryDirectory.appendingPathComponent("ride-ui-\(uuid.uuidString)")
        }
        #endif
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private func tell(_ event: RideEvent) { events?.record(event, at: now()) }

    // MARK: the plan, the days and what is shown

    var stops: [RideStop] { plan?.stops ?? [] }
    var tripDays: [String] {
        let first = saved.firstDay ?? dayKey(now())
        let start = dayFormatter.date(from: first) ?? now()
        let second = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
        return [first, dayKey(second)]
    }
    var visibleStops: [RideStop] { stops.filter { selectedDay.isEmpty || day(for: $0) == selectedDay } }
    var visiblePlan: RidePlan? {
        guard let plan else { return nil }
        let ids = Set(visibleStops.flatMap { $0.places.map(\.id) })
        return RidePlan(title: plan.title, notes: plan.notes, places: plan.places.filter { ids.contains($0.id) },
                        routes: plan.routes, polygons: plan.polygons, routeNotes: plan.routeNotes, warnings: plan.warnings)
    }
    /// One formatter for the model's life: `day(for:)` runs for every stop at every fix.
    private let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent; formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    private func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }
    func dayTitle(_ day: String) -> String {
        if day.isEmpty { return "All" }
        if day == dayKey(now()) { return "Today" }
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now()), day == dayKey(tomorrow) { return "Tomorrow" }
        return dayFormatter.date(from: day)?.formatted(.dateTime.month(.abbreviated).day()) ?? day
    }
    /// The owner's assignment, else the file's day marker, else the first day.
    func day(for stop: RideStop) -> String { day(for: stop, in: tripDays) }
    private func day(for stop: RideStop, in days: [String]) -> String {
        saved.days[stop.id] ?? stop.fileDay.map { days[$0 - 1] } ?? days[0]
    }
    func selectDay(_ day: String) {
        guard !running, day.isEmpty || tripDays.contains(day) else { return }
        selectedDay = day; selectedID = nil; showPosition = false; mapRevision = UUID()
    }
    func assign(_ stop: RideStop, to day: String) {
        guard !running, tripDays.contains(day), self.day(for: stop) != day else { return }
        saved.days[stop.id] = day
        saved.notified.remove(stop.id)
        if progress(stop) == .later { saved.progress[stop.id] = .pending }
        persist(); mapRevision = UUID()
        tell(.dayAssigned(stop: stop.id, day: day))
    }
    func moveUnfinishedToSecondDay() {
        guard !running else { return }
        for stop in stops where day(for: stop) == tripDays[0] && progress(stop) != .done {
            saved.days[stop.id] = tripDays[1]
            saved.notified.remove(stop.id)
            if progress(stop) == .later { saved.progress[stop.id] = .pending }
            tell(.dayAssigned(stop: stop.id, day: tripDays[1]))
        }
        persist(); mapRevision = UUID()
    }
    /// The other trip day's unfinished stops (not Done), which `moveUnfinished(to:)` would bring.
    func unfinished(notOn day: String) -> [RideStop] {
        stops.filter { self.day(for: $0) != day && progress($0) != .done }
    }
    /// Brings the other day's unfinished stops to `day`: the owner's tap on a day that has
    /// nothing left (the morning after a first day). Done stops stay where they were.
    func moveUnfinished(to day: String) {
        guard !running, tripDays.contains(day) else { return }
        for stop in unfinished(notOn: day) {
            saved.days[stop.id] = day
            saved.notified.remove(stop.id)
            if progress(stop) == .later { saved.progress[stop.id] = .pending }
            tell(.dayAssigned(stop: stop.id, day: day))
        }
        persist(); mapRevision = UUID()
    }
    private func initializeDays() {
        if saved.firstDay == nil { saved.firstDay = dayKey(now()); persist() }
        let today = dayKey(now())
        selectedDay = tripDays.contains(today) ? today : tripDays[0]
    }
    var selected: RideStop? { stops.first { $0.id == selectedID } }
    var offlineMap: URL? {
        let url = directory.appendingPathComponent("ride-map.pmtiles")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    func progress(_ stop: RideStop) -> RideProgress { saved.progress[stop.id] ?? .pending }

    // MARK: files

    func load() {
        guard !loaded else { return }; loaded = true
        do {
            #if targetEnvironment(simulator)
            // Isolated fixture storage; UI tests never overwrite an imported personal ride.
            if ProcessInfo.processInfo.arguments.contains("-rideUITest"),
               !FileManager.default.fileExists(atPath: directory.appendingPathComponent("ride.kml").path),
               let fixture = ProcessInfo.processInfo.environment["RIDE_TEST_KML"] {
                try prepareImport(Data(fixture.utf8)); confirmImport()
                // A saved state to start from (yesterday's first day, stops already Done).
                if let state = ProcessInfo.processInfo.environment["RIDE_TEST_STATE"] {
                    try Data(state.utf8).write(to: directory.appendingPathComponent("ride-state.json"), options: .atomic)
                }
            }
            // A KML chosen for import, as if picked in Files: opens the import preview.
            if ProcessInfo.processInfo.arguments.contains("-rideUITest"),
               let chosen = ProcessInfo.processInfo.environment["RIDE_TEST_PREVIEW_KML"] {
                try prepareImport(Data(chosen.utf8))
            }
            // A revised file to preview over the trip already there (the Files picker cannot
            // be driven by a test). Only previewed: the test chooses Save or Cancel.
            let revision = ProcessInfo.processInfo.arguments.contains("-rideUITest")
                ? ProcessInfo.processInfo.environment["RIDE_TEST_REVISION"] : nil
            #endif
            let stateURL = directory.appendingPathComponent("ride-state.json")
            if FileManager.default.fileExists(atPath: stateURL.path) {
                saved = try JSONDecoder().decode(RideSavedState.self, from: Data(contentsOf: stateURL))
                if !RideSavedState.radii.contains(saved.radius) { saved.radius = 100 }
            }
            let file = directory.appendingPathComponent("ride.kml")
            if FileManager.default.fileExists(atPath: file.path) { plan = try RidePlan.parse(Data(contentsOf: file)) }
            initializeDays()
            #if targetEnvironment(simulator)
            if let revision { try prepareImport(Data(revision.utf8)) }
            #endif
        } catch { self.error = "Could not load ride: \(error.localizedDescription)" }
    }
    func prepareImport(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do { try prepareImport(Data(contentsOf: url)) }
        catch { self.error = error.localizedDescription }
    }
    func prepareImport(_ data: Data) throws {
        try stage(RidePlan.parse(data), data: data)
    }
    /// KML text from the clipboard, through `PasteButton`: nothing is read without a tap.
    func preparePaste(_ text: String?) {
        do { let data = try RidePlan.pastedKML(text); try stage(RidePlan.parse(data), data: data) }
        catch { self.error = error.localizedDescription }
    }
    private func stage(_ parsed: RidePlan, data: Data) throws {
        // Days, progress and the route do not change under a running trip.
        guard !running else { throw RideImportError("Stop the trip before importing a new plan.") }
        previewData = data; preview = parsed; useFileDays = false
        diffPreview()
    }
    func setUseFileDays(_ value: Bool) {
        guard preview != nil, !running else { return }
        useFileDays = value; diffPreview()
    }
    private func diffPreview() {
        importDiff = preview.map {
            RidePlanDiff(active: plan, saved: saved, incoming: $0, tripDays: tripDays, useFileDays: useFileDays)
        }
    }
    /// Writes one of the trip's files, atomically. Tests replace it to make a write fail, or
    /// to look at the directory between the two writes of a save.
    var writeFile: (Data, URL) throws -> Void = { data, url in try data.write(to: url, options: .atomic) }

    /// Saves the previewed plan. Over a trip already here it is three writes, each atomic:
    /// the interim state (`RidePlanDiff.interim`, which reads correctly with the old KML and
    /// with the new one), the KML, then the final state. A failed write puts back what it
    /// can, leaves the trip in memory as it was, keeps the preview open and says so; only a
    /// save whose writes all succeeded reports `.imported` and `.replanned`.
    func confirmImport() {
        guard let data = previewData, let preview else { return }
        stop(reason: "import")
        // Worked out again against the state as it is now, not as it was when previewed.
        let diff = RidePlanDiff(active: plan, saved: saved, incoming: preview, tripDays: tripDays, useFileDays: useFileDays)
        let kmlURL = directory.appendingPathComponent("ride.kml")
        let stateURL = directory.appendingPathComponent("ride-state.json")
        let oldKML = try? Data(contentsOf: kmlURL), oldState = try? Data(contentsOf: stateURL)
        var stage = "the trip"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !diff.isFirst { stage = "progress"; try writeFile(JSONEncoder().encode(diff.interim), stateURL) }
            do { stage = "the route"; try writeFile(data, kmlURL) }
            catch { putBack(oldState, stateURL); throw error }
            if !diff.isFirst {
                do { stage = "progress"; try writeFile(JSONEncoder().encode(diff.saved), stateURL) }
                catch {
                    // The new KML with the interim state reads correctly, but say nothing
                    // changed only if the old KML could be put back.
                    if putBack(oldKML, kmlURL) { putBack(oldState, stateURL); throw error }
                    saved = diff.interim; adopt(preview)
                    self.error = "The new plan was saved, but some day changes were not: \(error.localizedDescription)"
                    return
                }
            }
        } catch {
            self.error = "Could not save \(stage); the trip is as it was: \(error.localizedDescription)"
            return
        }
        if !diff.isFirst { saved = diff.saved }
        adopt(preview)
        error = nil
        tell(.imported(places: preview.places.count, stops: preview.stops.count))
        if !diff.isFirst {
            tell(.replanned(added: diff.added.map(\.id), changed: diff.changed.map(\.id),
                            gone: diff.gone.map(\.id), regrouped: diff.regrouped))
        }
    }
    private func adopt(_ preview: RidePlan) {
        plan = preview; selectedID = nil; showPosition = false; cameraRequest += 1; mapCamera = nil
        initializeDays()
        mapRevision = UUID()
        self.preview = nil; previewData = nil; importDiff = nil; useFileDays = false
    }
    /// Puts a file back as it was before a save (removes it if there was none). Best effort.
    @discardableResult private func putBack(_ old: Data?, _ url: URL) -> Bool {
        if let old { return (try? writeFile(old, url)) != nil }
        return (try? FileManager.default.removeItem(at: url)) != nil || !FileManager.default.fileExists(atPath: url.path)
    }
    func cancelImport() { preview = nil; previewData = nil; importDiff = nil; useFileDays = false }
    /// The trip status an agent needs to revise the plan (`RideTripStatus`), nil with no trip.
    var tripStatus: RideTripStatus? {
        plan.map { RideTripStatus(plan: $0, tripDays: tripDays, day: day(for:), progress: progress(_:)) }
    }
    func setProgress(_ progress: RideProgress, for stop: RideStop) {
        saved.progress[stop.id] = progress
        // Explicitly choosing To go permits another proximity alert for this stop.
        if progress == .pending { saved.notified.remove(stop.id) }
        persist()
        tell(.progressChanged(stop: stop.id, to: progress, distance: fix.map { stop.distance(from: $0) },
                              accuracy: fix?.horizontalAccuracy))
    }
    func setRadius(_ radius: Double) {
        guard RideSavedState.radii.contains(radius) else { return }
        saved.radius = radius; persist()
    }
    private func persist() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: directory.appendingPathComponent("ride-state.json"), options: .atomic)
        } catch { self.error = "Progress could not be saved: \(error.localizedDescription)" }
    }

    // MARK: the session

    /// Whether Start trip has anything to do for the day shown.
    var canStart: Bool {
        plan != nil && notifications.enabled && !selectedDay.isEmpty
            && visibleStops.contains { !$0.isReference && progress($0) == .pending }
    }
    func start() {
        guard canStart else { return }
        activeDay = selectedDay; alerts.track = RideAlertTrack()
        running = true; gpsStatus = "Waiting for GPS"
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        tell(.sessionStarted(day: selectedDay, radius: saved.radius,
                             pending: visibleStops.filter { !$0.isReference && progress($0) == .pending }.count))
        authorizationChanged()
    }
    func stop() { stop(reason: "stop") }
    private func stop(reason: String) {
        let was = running
        running = false; activeDay = nil; fix = nil; gpsStatus = "Trip stopped"
        manager.stopUpdatingLocation(); manager.allowsBackgroundLocationUpdates = false
        if was { tell(.sessionStopped(reason: reason)) }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { authorizationChanged() }
    private func authorizationChanged() {
        guard running else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
        default:
            stop(reason: "location off"); gpsStatus = "Location off — enable precise location in Settings"
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Every fix of a batch, oldest first: iOS can hand over several at once after a
        // pause, and a stop passed in the earlier ones must not be skipped.
        for location in locations { take(location) }
    }
    private func take(_ location: CLLocation) {
        guard running else { return }
        let radius = saved.radius, days = tripDays
        let eligible: (RideStop) -> Bool = { [self] in
            day(for: $0, in: days) == activeDay && progress($0) == .pending
        }
        guard RideAlertGate.usable(location, now: now()) else {
            tell(.fixRejected(accuracy: location.horizontalAccuracy,
                              age: now().timeIntervalSince(location.timestamp), coordinate: location.coordinate))
            fix = nil; gpsStatus = "Waiting for accurate GPS"
            // Too rough to show a distance, yet it can still prove a stop is within the radius.
            let certain = RideAlertGate.certainlyWithin(stops, at: location, radius: radius, now: now(),
                                                        notified: saved.notified, eligible: eligible)
            alerts.track = RideAlertGate.track(alerts.track, afterRough: location, stops: stops, radius: radius, now: now())
            let due = certain.filter { !sending.contains("\(RideAlertKind.approach.rawValue):\($0.id)") }
            if !due.isEmpty { send(.approach, for: due, at: location, radius: radius) }
            return
        }
        fix = location; gpsStatus = "Trip active · GPS ±\(Int(location.horizontalAccuracy)) m"
        tell(.fixAccepted(location))
        let decision = RideAlertGate.decide(stops, at: location, radius: radius, switches: alerts.switches,
                                            notified: saved.notified, records: alerts.records, track: alerts.track,
                                            eligible: eligible)
        alerts.track = decision.track
        for kind in RideAlertKind.allCases {
            let due = decision[kind].filter { !sending.contains("\(kind.rawValue):\($0.id)") }
            if !due.isEmpty { send(kind, for: due, at: location, radius: radius) }
        }
    }
    /// One alert of `kind` shared by `due`; what it records only once iOS has taken it.
    private func send(_ kind: RideAlertKind, for due: [RideStop], at location: CLLocation, radius: Double) {
        let keys = Set(due.map { "\(kind.rawValue):\($0.id)" })
        let ids = due.map(\.id), distances = due.map { $0.distance(from: location) }
        sending.formUnion(keys)
        Task {
            defer { sending.subtract(keys) }
            guard running else { return }
            if await notifications.add(RideNotifications.request(kind, for: due, radius: radius)) {
                if kind == .approach { saved.notified.formUnion(ids); persist() }
                alerts.sent(kind, stops: ids, distances: distances)
                if kind == .approach {
                    tell(.alertSent(stops: ids, distances: distances, accuracy: location.horizontalAccuracy))
                } else {
                    tell(.followUpSent(kind: kind, stops: ids, distances: distances, accuracy: location.horizontalAccuracy))
                }
            } else {
                tell(.alertFailed(stops: ids))
            }
        }
    }
    /// The owner's tap on a trip alert, from the lock screen, a banner or a watch. Done and
    /// Later go through `setProgress` as a tap in the app does; a stop that is gone, an
    /// area label or an alert for several stops changes nothing.
    func answer(_ reply: RideNotificationReply) {
        load()
        let stop = reply.stop.flatMap { id in stops.first { $0.id == id && !$0.isReference } }
        switch reply.action {
        case .open:
            alerts.opened.send()
            if let stop { open(stop) }
        case .done, .later:
            guard let stop else { return }
            let to: RideProgress = reply.action == .done ? .done : .later
            guard progress(stop) != to else { return }
            tell(.alertAnswered(stop: stop.id, to: to))
            setProgress(to, for: stop)
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        guard running else { return }
        fix = nil; gpsStatus = "GPS unavailable: \(error.localizedDescription)"
        tell(.gpsFailed(error.localizedDescription))
    }

    // MARK: the map's camera

    func focus(_ stop: RideStop?) {
        selectedID = stop?.id; showPosition = false; cameraRequest += 1
    }
    func locate() { showPosition = true; cameraRequest += 1 }
    /// A pin or a row was chosen: its detail opens.
    func open(_ stop: RideStop) { focus(stop); detailShown = true }
}
#endif
