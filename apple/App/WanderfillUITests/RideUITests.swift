import CoreLocation
import XCTest

@MainActor final class RideUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private func prepare() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic ride coordinates are simulator-only.")
        #endif
        continueAfterFailure = false
        app.launchArguments = ["-ride", "-rideUITest"]
        app.launchEnvironment["RIDE_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["RIDE_TEST_KML"] = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Test ride</name>
        <Placemark><name>Test stop</name><description>Test (серия 68), id 999
        остановка 1 из 1</description><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
        </Document></kml>
        """
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.orientation = .portrait
        move(lat: -27.11)
        app.launch()
        XCTAssertTrue(app.segmentedControls["ride.day"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["ride.stop.1"].waitForExistence(timeout: 5))
    }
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
    func testRideBackgroundAlertAndProgressSurviveReopening() throws {
        try prepare()
        if app.buttons["ride.enableNotifications"].waitForExistence(timeout: 2) {
            app.buttons["ride.enableNotifications"].tap()
            if springboard.buttons["Allow"].waitForExistence(timeout: 5) { springboard.buttons["Allow"].tap() }
        }
        app.buttons["ride.start"].tap()
        XCTAssertTrue(springboard.buttons["Allow While Using App"].waitForExistence(timeout: 10))
        springboard.buttons["Allow While Using App"].tap()
        let active = NSPredicate(format: "label BEGINSWITH 'Trip active'")
        expectation(for: active, evaluatedWith: app.staticTexts["ride.status"])
        waitForExpectations(timeout: 15)
        XCUIDevice.shared.press(.home)
        move(lat: -27.1001)
        XCTAssertTrue(springboard.staticTexts["Nearby: Test stop"].waitForExistence(timeout: 15))
        capture("Ride notification in background")
        app.activate()
        openFirstStop()
        app.segmentedControls["ride.progress"].buttons["Done"].tap()
        app.buttons["Close"].tap()
        app.buttons["ride.stop"].tap()
        // Stop asks once (a pocket must not end the alerts).
        XCTAssertTrue(app.buttons["ride.stopConfirm"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["ride.stopConfirm"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Trip stopped"].waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["Done"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Trip stopped"].exists)
        capture("Ride progress after relaunch")
        app.buttons["Map"].tap()
        XCTAssertTrue(app.buttons["Trips"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Ride"].exists)
        app.buttons["Trips"].tap()
        XCTAssertTrue(app.staticTexts["Done"].waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["ride.start"].isHittable)
        capture("Ride landscape")
    }
    func testTripsTabAndTwoDayPlanningSurviveRelaunch() throws {
        try prepare()
        XCTAssertTrue(app.buttons["Map"].exists)
        XCTAssertTrue(app.buttons["From photos"].exists)
        XCTAssertTrue(app.buttons["Trips"].isSelected)
        openFirstStop()
        app.segmentedControls["ride.assignDay"].buttons["Tomorrow"].tap()
        app.buttons["Close"].tap()
        app.segmentedControls["ride.day"].buttons["Tomorrow"].tap()
        XCTAssertTrue(app.buttons["ride.stop.1"].waitForExistence(timeout: 5))
        capture("Trips tab with tomorrow's stop")
        app.terminate(); app.launch()
        XCTAssertTrue(app.segmentedControls["ride.day"].waitForExistence(timeout: 10))
        app.segmentedControls["ride.day"].buttons["Tomorrow"].tap()
        XCTAssertTrue(app.buttons["ride.stop.1"].waitForExistence(timeout: 5))
        app.buttons["From photos"].tap()
        app.buttons["Trips"].tap()
        XCTAssertTrue(app.buttons["ride.stop.1"].waitForExistence(timeout: 5))
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func openFirstStop() {
        let row = app.buttons["ride.stop.1"]
        let control = app.buttons["ride.stop"].exists ? app.buttons["ride.stop"] : app.buttons["ride.start"]
        for _ in 0..<4 {
            if row.isHittable && row.frame.maxY < control.frame.minY - 15 { break }
            app.collectionViews.firstMatch.swipeUp()
        }
        row.tap()
        XCTAssertTrue(app.segmentedControls["ride.assignDay"].waitForExistence(timeout: 5))
    }
}
