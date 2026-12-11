import CoreLocation
import XCTest

/// The trip's three alerts as real banners over SpringBoard, with the app in the
/// background, and the Later action on a banner. Made-up stop, simulated GPS.
@MainActor final class RideAlertUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    /// Metres in a degree of latitude at the stop, as Core Location measures it.
    private let perDegree = CLLocation(latitude: -27.1, longitude: -109.4)
        .distance(from: CLLocation(latitude: -26.1, longitude: -109.4))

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
        north(1000)
        app.launch()
        XCTAssertTrue(app.segmentedControls["ride.day"].waitForExistence(timeout: 15))
        if app.buttons["ride.enableNotifications"].waitForExistence(timeout: 2) {
            app.buttons["ride.enableNotifications"].tap()
            if springboard.buttons["Allow"].waitForExistence(timeout: 5) { springboard.buttons["Allow"].tap() }
        }
    }
    override func tearDownWithError() throws {
        #if targetEnvironment(simulator)
        MainActor.assumeIsolated {
            XCUIApplication().terminate(); XCUIDevice.shared.location = nil
            XCUIDevice.shared.orientation = .portrait
        }
        #endif
    }
    /// Puts the simulated phone `metres` north of the stop.
    private func north(_ metres: Double) {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: -27.1 + metres / perDegree, longitude: -109.4), altitude: 0,
            horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date()))
    }
    private func startTrip() {
        app.buttons["ride.start"].tap()
        XCTAssertTrue(springboard.buttons["Allow While Using App"].waitForExistence(timeout: 10))
        springboard.buttons["Allow While Using App"].tap()
        expectation(for: NSPredicate(format: "label BEGINSWITH 'Trip active'"), evaluatedWith: app.staticTexts["ride.status"])
        waitForExpectations(timeout: 15)
    }
    private func banner(_ title: String) -> XCUIElement {
        springboard.staticTexts.matching(NSPredicate(format: "label == %@", title)).firstMatch
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testApproachArrivalAndLeavingInTheBackground() throws {
        try prepare()
        // The options: one row in the bar, a sheet with the switches and the advice.
        let row = app.buttons["ride.alertOptions"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        capture("Alert options row")
        row.tap()
        XCTAssertTrue(app.switches["ride.alert.leaving"].waitForExistence(timeout: 5))
        capture("Alert options sheet")
        // Under the switches: below the fold of a medium sheet on the folded Duo.
        if !app.staticTexts["ride.alert.timeSensitive"].exists { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["ride.alert.timeSensitive"].exists)
        app.swipeUp()
        capture("Alert options sheet, advice")
        app.buttons["ride.alert.close"].tap()
        XCTAssertFalse(app.switches["ride.alert.leaving"].waitForExistence(timeout: 2))

        startTrip()
        XCUIDevice.shared.press(.home)
        north(90)
        XCTAssertTrue(banner("Nearby: Test stop").waitForExistence(timeout: 15))
        capture("Approach banner")
        north(10)
        XCTAssertTrue(banner("At Test stop").waitForExistence(timeout: 15))
        capture("Arrival banner")
        // Walking on without touching anything: beyond 140 m for 20 s.
        north(200)
        let leaving = banner("Leaving Test stop — still To go")
        XCTAssertFalse(leaving.waitForExistence(timeout: 12))
        north(220)
        sleep(10)
        north(240)
        XCTAssertTrue(leaving.waitForExistence(timeout: 15))
        capture("Leaving banner")
        app.activate()
        app.buttons["ride.stop"].tap()
        // Stop asks once (the layout's guard against a pocket tap).
        if RideUI.stopConfirm(app).waitForExistence(timeout: 5) { RideUI.stopConfirm(app).tap() }
        XCTAssertTrue(app.staticTexts["Trip stopped"].waitForExistence(timeout: 5))
    }

    func testLaterOnTheBannerMarksTheStop() throws {
        try prepare()
        startTrip()
        XCUIDevice.shared.press(.home)
        north(90)
        let title = banner("Nearby: Test stop")
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.press(forDuration: 1.2)
        let later = springboard.buttons["Later"]
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        XCTAssertTrue(springboard.buttons["Done"].exists)
        capture("Banner actions")
        later.tap()
        app.activate()
        XCTAssertTrue(app.staticTexts["Later"].waitForExistence(timeout: 10))
        capture("Stop Later after the banner")
        // To go again in the app, with the app in front: the alert comes as a banner there too.
        app.buttons["ride.stop.1"].tap()
        XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5))
        app.segmentedControls["ride.progress"].buttons["To go"].tap()
        app.buttons["Close"].tap()
        north(300)
        sleep(2)
        north(90)
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        capture("Approach banner in front of the app")
        app.buttons["ride.stop"].tap()
        // Stop asks once (the layout's guard against a pocket tap).
        if RideUI.stopConfirm(app).waitForExistence(timeout: 5) { RideUI.stopConfirm(app).tap() }
        // A To go row carries no word of its own (only Done and Later do); the day's count says it.
        let summary = app.staticTexts["ride.daySummary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.hasPrefix("1 to go"), summary.label)
    }
}
