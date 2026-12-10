#if DEBUG
import CoreLocation
import SwiftUI

/// Foreground field probe. The owner chooses a test point by standing there.
struct NearbyProbe: View {
    @StateObject private var probe = ProbeLocation()

    var body: some View {
        VStack(spacing: 20) {
            Text("Nearby field test").font(.title)
            Text(probe.status)
            if let fix = probe.fix {
                Text("GPS ±\(Int(fix.horizontalAccuracy)) m")
                if let anchor = probe.anchor {
                    Text("\(Int(fix.distance(from: anchor))) m to test point")
                    Text("Nearby alerts: \(probe.alerts)")
                }
            }
            Button("Use my position as test point") { probe.setAnchor() }
                .disabled(probe.fix == nil)
        }
        .padding()
        .onAppear { probe.start() }
        .onDisappear { probe.stop() }
    }
}

private final class ProbeLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var fix: CLLocation?
    @Published var anchor: CLLocation?
    @Published var alerts = 0
    @Published var status = "Waiting for an accurate location"
    private let manager = CLLocationManager()
    private var gate = NearbyProbeGate()

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        locationManagerDidChangeAuthorization(manager)
    }

    func stop() { manager.stopUpdatingLocation() }

    func setAnchor() {
        guard let fix, abs(fix.timestamp.timeIntervalSinceNow) <= 15 else {
            status = "Waiting for a fresh location"
            return
        }
        anchor = fix
        alerts = 0
        gate = NearbyProbeGate()
        status = "Walk at least 100 m away, then return"
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
        default:
            fix = nil
            status = "Location unavailable. Check location access in Settings."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, (0...20).contains(last.horizontalAccuracy),
              abs(last.timestamp.timeIntervalSinceNow) <= 15 else {
            fix = nil
            status = "Waiting for an accurate location"
            return
        }
        fix = last
        guard let anchor else {
            status = "Ready to set the test point"
            return
        }
        let distance = last.distance(from: anchor)
        gate.update(distance: distance)
        alerts = gate.alerts
        status = gate.armed ? "Armed. Return within 50 m." :
            (alerts == 0 ? "Walk at least 100 m away, then return" : "Test point nearby")
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        fix = nil
        status = "Location unavailable: \(error.localizedDescription)"
    }
}
#endif
