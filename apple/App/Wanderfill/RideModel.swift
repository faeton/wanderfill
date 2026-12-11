#if DEBUG
import Combine
import CoreLocation
import Foundation

enum RideProgress: String, Codable, CaseIterable {
    case pending = "To go", done = "Done", later = "Later"
}

struct RideSavedState: Codable {
    var progress: [String: RideProgress] = [:]
    var notified: Set<String> = []
    var radius: Double = 100
    var firstDay: String?
    var days: [String: String] = [:]

    init() {}
    private enum CodingKeys: String, CodingKey { case progress, notified, radius, firstDay, days }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        progress = try values.decodeIfPresent([String: RideProgress].self, forKey: .progress) ?? [:]
        notified = try values.decodeIfPresent(Set<String>.self, forKey: .notified) ?? []
        radius = try values.decodeIfPresent(Double.self, forKey: .radius) ?? 100
        firstDay = try values.decodeIfPresent(String.self, forKey: .firstDay)
        days = try values.decodeIfPresent([String: String].self, forKey: .days) ?? [:]
    }
}

/// Local route progress, never evidence of a visit and never sent to a profile.
@MainActor final class RideModel: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var plan: RidePlan?
    @Published private(set) var saved = RideSavedState()
    @Published private(set) var running = false
    @Published private(set) var fix: CLLocation?
    @Published private(set) var gpsStatus = "Trip stopped"
    /// Empty means the all-days planning view. Dates are stored, not rolling labels.
    @Published private(set) var selectedDay = ""
    @Published private(set) var activeDay: String?
    @Published var error: String?
    @Published var selectedID: String?
    @Published var preview: RidePlan?
    @Published var cameraRequest = 0
    @Published var showPosition = false
    @Published private(set) var mapRevision = UUID()
    let notifications: ProbeNotifications
    let directory: URL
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
        super.init()
        manager.delegate = self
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
    private var dayFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current; formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }
    private func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }
    func dayTitle(_ day: String) -> String {
        if day.isEmpty { return "All" }
        if day == dayKey(now()) { return "Today" }
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now()), day == dayKey(tomorrow) { return "Tomorrow" }
        return dayFormatter.date(from: day)?.formatted(.dateTime.month(.abbreviated).day()) ?? day
    }
    func day(for stop: RideStop) -> String { saved.days[stop.id] ?? tripDays[0] }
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
    }
    func moveUnfinishedToSecondDay() {
        guard !running else { return }
        for stop in stops where day(for: stop) == tripDays[0] && progress(stop) != .done {
            saved.days[stop.id] = tripDays[1]
            saved.notified.remove(stop.id)
            if progress(stop) == .later { saved.progress[stop.id] = .pending }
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
    func load() {
        guard !loaded else { return }; loaded = true
        do {
            #if targetEnvironment(simulator)
            // Isolated fixture storage; UI tests never overwrite an imported personal ride.
            if ProcessInfo.processInfo.arguments.contains("-rideUITest"),
               !FileManager.default.fileExists(atPath: directory.appendingPathComponent("ride.kml").path),
               let fixture = ProcessInfo.processInfo.environment["RIDE_TEST_KML"] {
                try prepareImport(Data(fixture.utf8)); confirmImport()
            }
            #endif
            let stateURL = directory.appendingPathComponent("ride-state.json")
            if FileManager.default.fileExists(atPath: stateURL.path) {
                saved = try JSONDecoder().decode(RideSavedState.self, from: Data(contentsOf: stateURL))
                if ![20.0, 50, 100, 200].contains(saved.radius) { saved.radius = 100 }
            }
            let file = directory.appendingPathComponent("ride.kml")
            if FileManager.default.fileExists(atPath: file.path) { plan = try RidePlan.parse(Data(contentsOf: file)) }
            initializeDays()
        } catch { self.error = "Could not load ride: \(error.localizedDescription)" }
    }
    func prepareImport(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do { try prepareImport(Data(contentsOf: url)) }
        catch { self.error = error.localizedDescription }
    }
    func prepareImport(_ data: Data) throws {
        let parsed = try RidePlan.parse(data)
        previewData = data; preview = parsed
    }
    func confirmImport() {
        guard let data = previewData, let preview else { return }
        stop()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("ride.kml"), options: .atomic)
            plan = preview; selectedID = nil; showPosition = false; cameraRequest += 1
            initializeDays()
            mapRevision = UUID()
            self.preview = nil; previewData = nil; error = nil
        } catch { self.error = "Could not save ride: \(error.localizedDescription)" }
    }
    func cancelImport() { preview = nil; previewData = nil }
    func setProgress(_ progress: RideProgress, for stop: RideStop) {
        saved.progress[stop.id] = progress
        // Explicitly choosing To go permits another proximity alert for this stop.
        if progress == .pending { saved.notified.remove(stop.id) }
        persist()
    }
    func setRadius(_ radius: Double) {
        guard [20.0, 50, 100, 200].contains(radius) else { return }
        saved.radius = radius; persist()
    }
    private func persist() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: directory.appendingPathComponent("ride-state.json"), options: .atomic)
        } catch { self.error = "Progress could not be saved: \(error.localizedDescription)" }
    }
    func start() {
        guard plan != nil, notifications.enabled, !selectedDay.isEmpty,
              visibleStops.contains(where: { !$0.isReference && progress($0) == .pending }) else { return }
        activeDay = selectedDay
        running = true; gpsStatus = "Waiting for GPS"
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        authorizationChanged()
    }
    func stop() {
        running = false; activeDay = nil; fix = nil; gpsStatus = "Trip stopped"
        manager.stopUpdatingLocation(); manager.allowsBackgroundLocationUpdates = false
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
            stop(); gpsStatus = "Location off — enable precise location in Settings"
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard running else { return }
        guard let location = locations.last, (0...20).contains(location.horizontalAccuracy),
              abs(location.timestamp.timeIntervalSince(now())) <= 15 else {
            fix = nil; gpsStatus = "Waiting for accurate GPS"; return
        }
        fix = location; gpsStatus = "Trip active · GPS ±\(Int(location.horizontalAccuracy)) m"
        let nearby = stops.filter {
            day(for: $0) == activeDay && !$0.isReference && progress($0) == .pending && !saved.notified.contains($0.id)
            && !sending.contains($0.id) && $0.distance(from: location) <= saved.radius
        }
        guard !nearby.isEmpty else { return }
        let ids = Set(nearby.map(\.id))
        sending.formUnion(ids)
        Task {
            defer { sending.subtract(ids) }
            guard running else { return }
            let title = nearby.count == 1 ? "Nearby: \(nearby[0].name)" : "\(nearby.count) trip stops nearby"
            let body = nearby.count == 1 ? "Within \(Int(saved.radius)) m. Open Trips for access notes."
                : nearby.map(\.name).joined(separator: " · ")
            if await notifications.send(title: title, body: body) {
                saved.notified.formUnion(ids); persist()
            }
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        guard running else { return }
        fix = nil; gpsStatus = "GPS unavailable: \(error.localizedDescription)"
    }
    func focus(_ stop: RideStop?) {
        selectedID = stop?.id; showPosition = false; cameraRequest += 1
    }
    func locate() { showPosition = true; cameraRequest += 1 }
}
#endif
