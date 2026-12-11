import CoreLocation
import XCTest

/// The approach section and the nearby objects, on a made-up trip and a made-up catalogue,
/// with simulated positions. The simulator has no compass: the arrow is shown only through
/// an injected heading (`-rideHeading`).
@MainActor final class RideApproachUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    /// The stop's pin, written to four decimals.
    private let stopLat = -27.1234, stopLon = -109.4321
    /// 300 m south of the stop.
    private var southLat: Double { stopLat - 300 / 111_195 }

    private func prepare(heading: Double? = nil, magnetic: Bool = false, objects: Bool = true,
                         largestText: Bool = false) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic ride coordinates are simulator-only.")
        #endif
        continueAfterFailure = false
        app.launchArguments = ["-ride", "-rideUITest"]
        if let heading { app.launchArguments += ["-rideHeading", "\(heading)"] }
        if magnetic { app.launchArguments += ["-rideHeadingMagnetic"] }
        if largestText { app.launchArguments += ["-rideApproachLargestText"] }
        app.launchEnvironment["RIDE_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["RIDE_TEST_KML"] = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Test ride</name>
        <Placemark><name>Test falls</name><description>Test falls (серия 68), id 999
        остановка 1 из 1
        Gate opens at nine; the path down is steep.</description><Point><coordinates>\(stopLon),\(stopLat),0</coordinates></Point></Placemark>
        <Placemark><name>Route</name><LineString><coordinates>\(stopLon),-27.13 \(stopLon),-27.12</coordinates></LineString></Placemark>
        </Document></kml>
        """
        if objects {
            // 999 is the trip's own stop; 501 is 55 m north of it on the route; 502 about
            // 90 m off the route; 503 far away.
            app.launchEnvironment["RIDE_TEST_OBJECTS"] =
                "68,999,\(stopLat),\(stopLon);68,501,-27.1229,\(stopLon);26,502,-27.1250,-109.4330;26,503,-27.6,-109.4"
        }
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.orientation = .portrait
        move(lat: southLat)
        app.launch()
        XCTAssertTrue(app.segmentedControls["ride.day"].waitForExistence(timeout: 15))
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
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: stopLon), altitude: 0,
            horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date()))
    }
    private func startTrip() {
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
    }
    /// Scrolls the stops list until the element is above the controls.
    private func reveal(_ element: XCUIElement) {
        let control = app.buttons["ride.stop"].exists ? app.buttons["ride.stop"] : app.buttons["ride.start"]
        for _ in 0..<20 {
            if element.exists && element.isHittable && element.frame.maxY < control.frame.minY - 10 { return }
            // On the stops list itself: a fixed fraction of the window can land on the trip
            // controls, which do not scroll.
            let list = app.collectionViews["ride.list"]
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            // Slowly and held at the end: no fling past a short list's visible part.
            start.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }
    /// A drag inside the window, from and to fractions of its height: a list under a map
    /// has no element that stays put to swipe on.
    private func drag(from: Double, to: Double) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
    }
    private func openStop() {
        let row = app.buttons["ride.stop.1"]
        let control = app.buttons["ride.stop"].exists ? app.buttons["ride.stop"] : app.buttons["ride.start"]
        for _ in 0..<12 {
            if row.exists && row.isHittable && row.frame.maxY < control.frame.minY - 15 { break }
            // Down the stops list itself (a fixed point of the window can be the map).
            let list = app.collectionViews["ride.list"]
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        }
        row.tap()
        XCTAssertTrue(app.segmentedControls["ride.assignDay"].waitForExistence(timeout: 5))
    }
    /// Scrolls the open stop's sheet until the element is on screen.
    private func revealInSheet(_ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) {
            drag(from: 0.8, to: 0.35)
        }
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testApproachWithoutCompassAndNearbyObjects() throws {
        try prepare()
        // Stopped: the objects along the drawn route, not the trip's own, and the reach.
        let onRoute = app.buttons["ride.nearby.68.501"]
        reveal(onRoute)
        XCTAssertTrue(onRoute.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["ride.nearby.26.502"].exists)
        XCTAssertFalse(app.buttons["ride.nearby.68.999"].exists)
        XCTAssertFalse(app.buttons["ride.nearby.26.503"].exists)
        XCTAssertTrue(onRoute.label.contains("drawn route"), onRoute.label)
        let reach = app.staticTexts["ride.reach"]
        XCTAssertTrue(reach.exists)
        XCTAssertTrue(reach.label.hasPrefix("At 50 m the drawn route reaches 1 of 1 stops"), reach.label)
        capture("Nearby along the route, stopped")

        // Stopped: the approach says how to get a position and invents none.
        openStop()
        let none = app.staticTexts["ride.approach.none"]
        revealInSheet(none)
        XCTAssertTrue(none.exists)
        XCTAssertFalse(app.staticTexts["ride.approach.distance"].exists)
        app.buttons["Close"].tap()

        startTrip()
        // Running: around the fix, with direction words.
        let around = app.buttons["ride.nearby.68.501"]
        reveal(around)
        let north = NSPredicate(format: "label CONTAINS 'north'")
        expectation(for: north, evaluatedWith: around)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.buttons["ride.nearby.26.502"].exists)
        XCTAssertFalse(app.buttons["ride.nearby.68.999"].exists)
        capture("Nearby around the fix, running")

        // A row opens the object's facts, with Open in Maps and a Close.
        around.tap()
        XCTAssertTrue(app.buttons["ride.nearby.openInMaps"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Object 501"].exists)
        capture("Nearby object facts")
        app.buttons["ride.nearby.close"].tap()

        openStop()
        let distance = app.staticTexts["ride.approach.distance"]
        revealInSheet(distance)
        XCTAssertTrue(distance.waitForExistence(timeout: 10))
        XCTAssertEqual(distance.label, "300 m")
        XCTAssertEqual(app.staticTexts["ride.approach.direction"].label, "To the north")
        XCTAssertFalse(app.descendants(matching: .any)["ride.approach.arrow"].exists, "no compass, no arrow")
        XCTAssertTrue(app.staticTexts["ride.approach.compass"].label.hasPrefix("No compass reading"))
        XCTAssertTrue(app.staticTexts["ride.approach.accuracy"].label.hasPrefix("GPS ±5 m"))
        capture("Approach without a compass")
    }

    func testApproachArrowWithInjectedHeadingAndNoCatalogue() throws {
        try prepare(heading: 90, objects: false)
        let missing = app.staticTexts["ride.nearby.missing"]
        reveal(missing)
        XCTAssertTrue(missing.waitForExistence(timeout: 10))
        startTrip()
        openStop()
        let arrow = app.descendants(matching: .any)["ride.approach.arrow"]
        revealInSheet(arrow)
        XCTAssertTrue(arrow.waitForExistence(timeout: 10))
        // Facing east, the stop to the north is a quarter turn to the left.
        XCTAssertEqual(arrow.label, "90 degrees to the left")
        XCTAssertEqual(app.staticTexts["ride.approach.distance"].label, "300 m")
        XCTAssertTrue(app.staticTexts["ride.approach.compass"].label.hasPrefix("Arrow from the top of the phone"))
        capture("Approach with an injected heading")
    }

    func testMagneticOnlyHeadingGivesWordsAndNoArrow() throws {
        try prepare(heading: 90, magnetic: true, objects: false)
        startTrip()
        openStop()
        let distance = app.staticTexts["ride.approach.distance"]
        revealInSheet(distance)
        XCTAssertTrue(distance.waitForExistence(timeout: 10))
        XCTAssertEqual(distance.label, "300 m")
        XCTAssertEqual(app.staticTexts["ride.approach.direction"].label, "To the north")
        XCTAssertFalse(app.descendants(matching: .any)["ride.approach.arrow"].exists,
                       "a magnetic heading against true bearings would be off by the declination")
        XCTAssertTrue(app.staticTexts["ride.approach.compass"].label.hasPrefix("The compass gives only magnetic north"))
        capture("Approach with only a magnetic heading")
    }

    func testApproachAtTheLargestTextSize() throws {
        try prepare(heading: 45, objects: true, largestText: true)
        startTrip()
        openStop()
        let distance = app.staticTexts["ride.approach.distance"]
        revealInSheet(distance)
        XCTAssertTrue(distance.waitForExistence(timeout: 10))
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(distance.frame.maxX, window.maxX)
        XCTAssertGreaterThanOrEqual(distance.frame.minX, window.minX)
        let arrow = app.descendants(matching: .any)["ride.approach.arrow"]
        XCTAssertTrue(arrow.exists)
        XCTAssertLessThanOrEqual(arrow.frame.maxX, window.maxX)
        capture("Approach at the largest text size")
        let direction = app.staticTexts["ride.approach.direction"]
        revealInSheet(direction)
        XCTAssertLessThanOrEqual(direction.frame.maxX, window.maxX)
        capture("Approach at the largest text size, scrolled")
    }
}
