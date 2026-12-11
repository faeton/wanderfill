#if DEBUG
import Combine
import CoreLocation

/// The probe uses real Core Location by default. Tests supply a manager and clock;
/// no test controls or synthetic positions are added to the app's UI.
protocol ProbeLocationManaging: AnyObject {
    var delegate: (any CLLocationManagerDelegate)? { get set }
    var desiredAccuracy: CLLocationAccuracy { get set }
    var allowsBackgroundLocationUpdates: Bool { get set }
    var showsBackgroundLocationIndicator: Bool { get set }
    var pausesLocationUpdatesAutomatically: Bool { get set }
    var activityType: CLActivityType { get set }
    var authorizationStatus: CLAuthorizationStatus { get }
    func requestWhenInUseAuthorization()
    func startUpdatingLocation()
    func stopUpdatingLocation()
}

extension CLLocationManager: ProbeLocationManaging {}

@MainActor
final class ProbeLocation: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var fix: CLLocation?
    @Published private(set) var anchor: CLLocation?
    @Published private(set) var alerts = 0
    @Published private(set) var status = "Waiting for an accurate location"
    @Published private(set) var isRunning = false
    @Published private(set) var sessionActive = false
    var onEvent: (NearbyProbeGate.Event) -> Void = { _ in }
    private let manager: any ProbeLocationManaging
    private let now: () -> Date
    private var gate = NearbyProbeGate()

    init(manager: any ProbeLocationManaging = CLLocationManager(),
         now: @escaping () -> Date = Date.init) {
        self.manager = manager
        self.now = now
        super.init()
    }

    func start() {
        isRunning = true
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        authorizationChanged()
    }

    func stop() {
        isRunning = false
        sessionActive = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        fix = nil
        status = "Test stopped"
    }

    func setAnchor() {
        guard isRunning, let fix, abs(fix.timestamp.timeIntervalSince(now())) <= 15 else {
            status = "Waiting for a fresh location"
            return
        }
        anchor = fix
        alerts = 0
        gate = NearbyProbeGate()
        sessionActive = true
        manager.allowsBackgroundLocationUpdates = true
        // Start while still in the foreground so When In Use permission can continue
        // this explicitly started session when locked. Stop turns it off again.
        manager.startUpdatingLocation()
        status = "Walk at least 50 m away, then return"
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationChanged()
    }

    private func authorizationChanged() {
        guard isRunning else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
        default:
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
            sessionActive = false
            fix = nil
            status = "Location unavailable. Check location access in Settings."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isRunning else { return }
        guard let last = locations.last, (0...20).contains(last.horizontalAccuracy),
              abs(last.timestamp.timeIntervalSince(now())) <= 15 else {
            fix = nil
            status = "Waiting for an accurate location"
            return
        }
        fix = last
        guard sessionActive, let anchor else {
            status = "Ready to set the test point"
            return
        }
        let event = gate.update(distance: last.distance(from: anchor))
        alerts = gate.alerts
        status = gate.armed ? "Armed. Return within 20 m." :
            (alerts == 0 ? "Walk at least 50 m away, then return" : "Test point nearby")
        if let event { onEvent(event) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        guard isRunning else { return }
        fix = nil
        status = "Location unavailable: \(error.localizedDescription)"
    }
}
#endif
