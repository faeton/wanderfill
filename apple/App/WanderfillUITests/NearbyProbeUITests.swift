import CoreLocation
import XCTest

/// Synthetic coordinates on the simulator only. The app still receives actual Core
/// Location callbacks; no account, photo library or network is involved in the probe.
@MainActor final class NearbyProbeUITests: XCTestCase {
    private let app = XCUIApplication()
    private let origin = CLLocation(latitude: 37.3349, longitude: -122.0090)

    private func prepare() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Automated location injection is restricted to the simulator.")
        #endif
        continueAfterFailure = false
        app.launchArguments = ["-nearbyProbe"]
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.orientation = .portrait
        simulate(north: 0)
    }

    override func tearDownWithError() throws {
        #if targetEnvironment(simulator)
        MainActor.assumeIsolated {
            XCUIApplication().terminate()
            XCUIDevice.shared.location = nil
            XCUIDevice.shared.orientation = .portrait
        }
        #endif
    }

    func testTwoWalksCountOnceEachAndAnchorCanBeReset() throws {
        try prepare()
        launchAndAnswerPermission("Allow While Using App")
        expect("nearby.status", "Ready to set the test point")
        enableNotifications()
        app.buttons["nearby.setAnchor"].tap()
        expectCount(0)

        move(north: 60)
        expect("nearby.status", "Armed. Return within 20 m.")
        expectCount(0)
        move(north: 35)
        expectCount(0)
        move(north: 10)
        expectCount(1)
        expect("nearby.status", "Test point nearby")
        for north in [15.0, 30, 10] {
            move(north: north)
            expectCount(1)
        }
        move(north: 60)
        expect("nearby.status", "Armed. Return within 20 m.")
        move(north: 10)
        expectCount(2)
        capture("Two walks, portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        expectCount(2)
        if !app.buttons["nearby.setAnchor"].isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(app.buttons["nearby.setAnchor"].isHittable)
        app.buttons["nearby.setAnchor"].tap()
        expectCount(0)
        expect("nearby.status", "Walk at least 50 m away, then return")
        capture("Anchor reset, landscape", checkVisible: false)
    }

    func testDeniedPermissionDisablesAnchorAndGrantRecovers() throws {
        try prepare()
        launchAndAnswerPermission("Don’t Allow")
        expect("nearby.status", "Location unavailable. Check location access in Settings.")
        XCTAssertFalse(app.buttons["nearby.setAnchor"].isEnabled)
        XCTAssertFalse(app.staticTexts["nearby.alerts"].exists)

        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        simulate(north: 0)
        launchAndAnswerPermission("Allow While Using App")
        expect("nearby.status", "Ready to set the test point")
        enableNotifications()
        XCTAssertTrue(app.buttons["nearby.setAnchor"].isEnabled)
    }

    func testNotificationsArePresentedInForegroundAndDuringBackgroundWalk() throws {
        try prepare()
        launchAndAnswerPermission("Allow While Using App")
        expect("nearby.status", "Ready to set the test point")
        enableNotifications()
        app.buttons["nearby.testNotification"].tap()
        expectBanner("Wanderfill notification test")
        app.buttons["nearby.setAnchor"].tap()
        expectCount(0)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
        simulate(north: 60)
        expectBanner("Test point armed")
        simulate(north: 10)
        expectBanner("Test point nearby")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Nearby notification while Wanderfill is in the background"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.activate()
        expectCount(1)
        for north in [15.0, 30, 10] {
            move(north: north)
            expectCount(1)
        }

        XCUIDevice.shared.press(.home)
        simulate(north: 60)
        expectBanner("Test point armed")
        simulate(north: 10)
        expectBanner("Test point nearby")
        app.activate()
        expectCount(2)
        app.buttons["nearby.stop"].tap()
        expect("nearby.status", "Test stopped")
        simulate(north: 60)
        simulate(north: 10)
        expect("nearby.status", "Test stopped")
        expectCount(2)
    }

    private func enableNotifications() {
        let button = app.buttons["nearby.enableNotifications"]
        if button.waitForExistence(timeout: 2) {
            button.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        expect("nearby.notifications", "Notifications enabled")
    }

    private func expectBanner(_ title: String) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(springboard.staticTexts[title].waitForExistence(timeout: 15),
                      "Missing notification banner: \(title)")
    }

    private func launchAndAnswerPermission(_ title: String) {
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let button = springboard.buttons[title]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "Missing location permission: \(title)")
        button.tap()
    }

    @discardableResult private func simulate(north: Double) -> CLLocation {
        let point = CLLocation(coordinate: CLLocationCoordinate2D(
            latitude: origin.coordinate.latitude + north / 111_000,
            longitude: origin.coordinate.longitude), altitude: 0,
            horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date())
        XCUIDevice.shared.location = XCUILocation(location: point)
        return point
    }

    private func move(north: Double) {
        let point = simulate(north: north)
        let distance = Int(point.distance(from: origin))
        expect("nearby.distance", "\(distance) m to test point")
    }

    private func expectCount(_ count: Int) {
        expect("nearby.alerts", "Nearby alerts: \(count)")
    }

    private func capture(_ name: String, checkVisible: Bool = true) {
        for id in checkVisible ? ["nearby.status", "nearby.accuracy", "nearby.distance", "nearby.alerts"] : [] {
            let element = app.staticTexts[id]
            XCTAssertTrue(element.isHittable, "\(id) must be visible")
            XCTAssertTrue(app.frame.contains(element.frame), "\(id) must fit in the app window")
        }
        // Capture the whole display to avoid orientation-dependent app screenshot cropping.
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Nearby probe: \(name)"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func expect(_ id: String, _ label: String,
                        file: StaticString = #filePath, line: UInt = #line) {
        let element = app.staticTexts[id]
        let condition = NSPredicate(format: "exists == true AND label == %@", label)
        let ready = XCTNSPredicateExpectation(predicate: condition, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed,
                       "Expected \(id): \(label); got \(element.exists ? element.label : "missing")",
                       file: file, line: line)
    }
}
