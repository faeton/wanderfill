import CoreLocation
import XCTest

/// The trip log on the real app: an alert at stop 1, stop 2 marked Done from afar, and the
/// Trip log section saying why stop 2 had no alert. Made-up stops near -27.1, -109.4.
@MainActor final class RideLogUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func tearDownWithError() throws {
        #if targetEnvironment(simulator)
        MainActor.assumeIsolated {
            XCUIApplication().terminate(); XCUIDevice.shared.location = nil
            XCUIDevice.shared.orientation = .portrait
        }
        #endif
    }
    private func move(lat: Double) {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: -109.4), altitude: 0,
            horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date()))
    }

    func testTripLogGivesTheReasonForADoneStopWithNoAlert() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic ride coordinates are simulator-only.")
        #endif
        continueAfterFailure = false
        app.launchArguments = ["-ride", "-rideUITest"]
        app.launchEnvironment["RIDE_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["RIDE_TEST_KML"] = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Log ride</name>
        <Placemark><name>North cove</name><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
        <Placemark><name>Far crater</name><Point><coordinates>-109.4,-27.13,0</coordinates></Point></Placemark>
        <Placemark><name>South rocks</name><Point><coordinates>-109.4,-27.14,0</coordinates></Point></Placemark>
        </Document></kml>
        """
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.orientation = .portrait
        move(lat: -27.105)
        app.launch()
        XCTAssertTrue(app.segmentedControls["ride.day"].waitForExistence(timeout: 15))
        if app.buttons["ride.enableNotifications"].waitForExistence(timeout: 2) {
            app.buttons["ride.enableNotifications"].tap()
            if springboard.buttons["Allow"].waitForExistence(timeout: 5) { springboard.buttons["Allow"].tap() }
        }
        app.buttons["ride.start"].tap()
        if springboard.buttons["Allow While Using App"].waitForExistence(timeout: 10) {
            springboard.buttons["Allow While Using App"].tap()
        }
        expectation(for: NSPredicate(format: "label BEGINSWITH 'Trip active'"), evaluatedWith: app.staticTexts["ride.status"])
        waitForExpectations(timeout: 15)

        // Walk past stop 1 with the app in the background: its alert.
        XCUIDevice.shared.press(.home)
        move(lat: -27.1003)
        XCTAssertTrue(springboard.staticTexts["Nearby: North cove"].waitForExistence(timeout: 15))
        app.activate()
        mark(1)
        // Stop 2 marked Done from about 3 km away, never having come near.
        mark(2)
        app.buttons["ride.stop"].tap()
        // Stop asks once (the layout's guard against a pocket tap).
        if RideUI.stopConfirm(app).waitForExistence(timeout: 5) { RideUI.stopConfirm(app).tap() }
        XCTAssertTrue(app.staticTexts["Trip stopped"].waitForExistence(timeout: 5))

        let reason = app.staticTexts["ride.log.reason.2"]
        scroll(to: reason)
        XCTAssertTrue(reason.label.hasPrefix("No alert: The closest accepted fix was"), reason.label)
        XCTAssertTrue(reason.label.hasSuffix("the alert radius was 100 m."), reason.label)
        // Stop 1's row is above stop 2's; on a short list it can be scrolled out of view.
        let first = app.staticTexts["ride.log.stop.1"]
        for _ in 0..<6 where !(first.exists && first.isHittable) { RideUI.scrollList(app, up: false) }
        XCTAssertTrue(first.exists)
        // The facts name the alert's stage first: approach, arrival or leaving.
        XCTAssertTrue(app.staticTexts["ride.log.facts.1"].label.hasPrefix("Approach "), app.staticTexts["ride.log.facts.1"].label)
        XCTAssertFalse(app.staticTexts["ride.log.reason.1"].exists)
        XCTAssertFalse(app.staticTexts["ride.log.stop.3"].exists)
        capture("Trip log after the trip")
        scroll(to: app.buttons["ride.log.clear"])
        XCTAssertTrue(app.buttons["ride.log.share"].isHittable)
        XCTAssertTrue(app.buttons["ride.log.clear"].isEnabled)
        capture("Trip log share and clear")
        for label in collectLabels() { XCTAssertFalse(label.lowercased().contains("visited"), label) }

        app.buttons["ride.log.clear"].tap()
        // The dialog's button, not the section's own Clear log (same label).
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Clear log' AND identifier != 'ride.log.clear'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture("Clear log confirmation")
        // Cancel, or (a popover has no Cancel button) a tap outside it; the log stays.
        RideUI.cancelConfirmation(app)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "the confirmation went away")
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
    }

    private func controlsTop() -> CGFloat {
        let control = app.buttons["ride.stop"].exists ? app.buttons["ride.stop"] : app.buttons["ride.start"]
        return control.frame.minY
    }
    private func scroll(to element: XCUIElement) {
        for _ in 0..<30 {
            if element.exists && element.isHittable && element.frame.maxY < controlsTop() - 10 { return }
            // On the stops list, slowly: its visible part can be short (the folded Duo).
            RideUI.scrollList(app)
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) not reachable")
    }
    private func mark(_ order: Int) {
        let row = app.buttons["ride.stop.\(order)"]
        for _ in 0..<6 {
            if row.exists && row.isHittable && row.frame.maxY < controlsTop() - 15 { break }
            // Toward the row: the list may open scrolled (to the selection, or where it was).
            let list = app.collectionViews["ride.list"]
            if !row.exists || row.frame.minY < list.frame.minY { list.swipeDown() } else { list.swipeUp() }
        }
        row.tap()
        XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5))
        app.segmentedControls["ride.progress"].buttons["Done"].tap()
        app.buttons["Close"].tap()
    }
    private func collectLabels() -> [String] {
        app.collectionViews.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label)
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
