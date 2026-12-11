#if DEBUG
import CoreLocation
import XCTest
@testable import Wanderfill

/// Exercises the same delegate callbacks as Core Location, without GPS or a sleep.
@MainActor final class ProbeLocationTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeProbe(_ manager: ProbeManager, now: (() -> Date)? = nil) -> ProbeLocation {
        let probe = ProbeLocation(manager: manager, now: now ?? { self.date })
        probe.start()
        return probe
    }

    private func fix(_ north: Double = 0, accuracy: Double = 5, age: Double = 0) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: 37 + north / 111_000,
                                                     longitude: -122),
                   altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5,
                   timestamp: date.addingTimeInterval(-age))
    }

    func testRequestsPermissionThenStartsAndStopsUpdates() {
        let manager = ProbeManager()
        manager.authorizationStatus = .notDetermined
        let probe = ProbeLocation(manager: manager)
        probe.start()
        XCTAssertTrue(manager.delegate === probe)
        XCTAssertEqual(manager.desiredAccuracy, kCLLocationAccuracyBest)
        XCTAssertEqual(manager.requests, 1)
        XCTAssertEqual(manager.starts, 0)
        for permission in [CLAuthorizationStatus.authorizedWhenInUse, .authorizedAlways] {
            manager.authorizationStatus = permission
            probe.locationManagerDidChangeAuthorization(manager.sender)
        }
        XCTAssertEqual(manager.starts, 2)
        probe.stop()
        XCTAssertEqual(manager.stops, 1)
    }

    func testDeniedAndRestrictedClearFixAndStopUpdates() {
        for permission in [CLAuthorizationStatus.denied, .restricted] {
            let manager = ProbeManager()
            let probe = makeProbe(manager)
            probe.locationManager(manager.sender, didUpdateLocations: [fix()])
            manager.authorizationStatus = permission
            probe.locationManagerDidChangeAuthorization(manager.sender)
            XCTAssertNil(probe.fix)
            XCTAssertEqual(manager.starts, 1)
            XCTAssertEqual(manager.stops, 1)
            XCTAssertEqual(probe.status, "Location unavailable. Check location access in Settings.")
            probe.setAnchor()
            XCTAssertNil(probe.anchor)
        }
    }

    func testFreshnessAndAccuracyLimits() {
        let manager = ProbeManager()
        let probe = makeProbe(manager)
        for valid in [fix(accuracy: 0), fix(accuracy: 20), fix(age: 15), fix(age: -15)] {
            probe.locationManager(manager.sender, didUpdateLocations: [valid])
            XCTAssertNotNil(probe.fix)
            XCTAssertEqual(probe.status, "Ready to set the test point")
        }
        for invalid in [fix(accuracy: -1), fix(accuracy: 20.01),
                        fix(age: 15.01), fix(age: -15.01)] {
            probe.locationManager(manager.sender, didUpdateLocations: [invalid])
            XCTAssertNil(probe.fix)
            XCTAssertEqual(probe.status, "Waiting for an accurate location")
            probe.setAnchor()
            XCTAssertNil(probe.anchor)
        }
    }

    func testAnchorRejectsAFixThatAgedWhileWaitingForTheTap() {
        let manager = ProbeManager()
        var now = date
        let probe = makeProbe(manager, now: { now })
        probe.locationManager(manager.sender, didUpdateLocations: [fix()])
        now = date.addingTimeInterval(16)
        probe.setAnchor()
        XCTAssertNil(probe.anchor)
        XCTAssertEqual(probe.status, "Waiting for a fresh location")
    }

    func testInvalidDepartureCannotArmAndInvalidReturnCannotCount() {
        let manager = ProbeManager()
        let probe = makeProbe(manager)
        var events: [NearbyProbeGate.Event] = []
        probe.onEvent = { events.append($0) }
        func send(_ value: CLLocation) {
            probe.locationManager(manager.sender, didUpdateLocations: [value])
        }
        send(fix())
        probe.setAnchor()
        send(fix(60, accuracy: 100))
        send(fix(60, age: 16))
        send(fix(10))
        XCTAssertEqual(probe.alerts, 0)
        send(fix(60))
        XCTAssertEqual(probe.status, "Armed. Return within 20 m.")
        send(fix(10, accuracy: 100))
        send(fix(10, age: 16))
        XCTAssertEqual(probe.alerts, 0)
        send(fix(10))
        XCTAssertEqual(probe.alerts, 1)
        for north in [5.0, 19, 21, 35, 45, 0] { send(fix(north)) }
        XCTAssertEqual(probe.alerts, 1)
        send(fix(60))
        send(fix(10))
        XCTAssertEqual(probe.alerts, 2)
        XCTAssertEqual(events, [.armed, .arrived(1), .armed, .arrived(2)])
    }

    func testResetAnchorClearsCountAndArmedState() {
        let manager = ProbeManager()
        let probe = makeProbe(manager)
        for north in [0.0, 120, 10, 130] {
            probe.locationManager(manager.sender, didUpdateLocations: [fix(north)])
            if north == 0 { probe.setAnchor() }
        }
        XCTAssertEqual(probe.alerts, 1)
        XCTAssertEqual(probe.status, "Armed. Return within 20 m.")
        probe.setAnchor()
        XCTAssertEqual(probe.alerts, 0)
        XCTAssertEqual(probe.anchor?.coordinate.latitude, fix(130).coordinate.latitude)
        probe.locationManager(manager.sender, didUpdateLocations: [fix(135)])
        XCTAssertEqual(probe.alerts, 0)
    }

    func testLatestFixInBatchIsUsedAndEmptyBatchIsUnavailable() {
        let manager = ProbeManager()
        let probe = makeProbe(manager)
        probe.locationManager(manager.sender, didUpdateLocations: [fix()])
        probe.setAnchor()
        probe.locationManager(manager.sender, didUpdateLocations: [fix(120), fix(10)])
        XCTAssertEqual(probe.fix?.coordinate.latitude, fix(10).coordinate.latitude)
        XCTAssertEqual(probe.alerts, 0)
        probe.locationManager(manager.sender, didUpdateLocations: [])
        XCTAssertNil(probe.fix)
        XCTAssertEqual(probe.status, "Waiting for an accurate location")
    }

    func testErrorIsVisibleAndNextValidFixRecoversWithoutLosingAnchor() {
        let manager = ProbeManager()
        let probe = makeProbe(manager)
        probe.locationManager(manager.sender, didUpdateLocations: [fix()])
        probe.setAnchor()
        probe.locationManager(manager.sender, didUpdateLocations: [fix(120)])
        let error = NSError(domain: kCLErrorDomain, code: CLError.locationUnknown.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "Test GPS unavailable"])
        probe.locationManager(manager.sender, didFailWithError: error)
        XCTAssertNil(probe.fix)
        XCTAssertNotNil(probe.anchor)
        XCTAssertEqual(probe.alerts, 0)
        XCTAssertEqual(probe.status, "Location unavailable: Test GPS unavailable")
        probe.locationManager(manager.sender, didUpdateLocations: [fix(10)])
        XCTAssertEqual(probe.alerts, 1)
        XCTAssertEqual(probe.status, "Test point nearby")
    }

    func testBackgroundUpdatesOnlyDuringExplicitSessionAndStopIgnoresLateFixes() {
        let manager = ProbeManager()
        let probe = makeProbe(manager)
        var events: [NearbyProbeGate.Event] = []
        probe.onEvent = { events.append($0) }
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        XCTAssertFalse(manager.pausesLocationUpdatesAutomatically)
        XCTAssertTrue(manager.showsBackgroundLocationIndicator)
        XCTAssertEqual(manager.activityType, .fitness)
        probe.locationManager(manager.sender, didUpdateLocations: [fix()])
        probe.setAnchor()
        XCTAssertTrue(manager.allowsBackgroundLocationUpdates)
        XCTAssertTrue(probe.sessionActive)
        probe.locationManager(manager.sender, didUpdateLocations: [fix(60)])
        XCTAssertEqual(events, [.armed])
        probe.stop()
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        XCTAssertFalse(probe.sessionActive)
        probe.locationManager(manager.sender, didUpdateLocations: [fix(10)])
        XCTAssertEqual(events, [.armed])
        XCTAssertEqual(probe.alerts, 0)
        XCTAssertEqual(probe.status, "Test stopped")
        XCTAssertEqual(manager.stops, 1)
        // Reopening GPS alone does not silently resume the old walk.
        probe.start()
        probe.locationManager(manager.sender, didUpdateLocations: [fix(10)])
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        XCTAssertEqual(events, [.armed])
    }

    func testDebugHostDeclaresTheRequiredBackgroundMode() {
        XCTAssertTrue((Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? [])
            .contains("location"))
    }
}

private final class ProbeManager: ProbeLocationManaging {
    weak var delegate: (any CLLocationManagerDelegate)?
    var desiredAccuracy: CLLocationAccuracy = 0
    var allowsBackgroundLocationUpdates = false
    var showsBackgroundLocationIndicator = false
    var pausesLocationUpdatesAutomatically = true
    var activityType: CLActivityType = .other
    var authorizationStatus: CLAuthorizationStatus = .authorizedWhenInUse
    var requests = 0
    var starts = 0
    var stops = 0
    // Only a delegate parameter; this manager never starts GPS or asks permission.
    let sender = CLLocationManager()
    func requestWhenInUseAuthorization() { requests += 1 }
    func startUpdatingLocation() { starts += 1 }
    func stopUpdatingLocation() { stops += 1 }
}
#endif
