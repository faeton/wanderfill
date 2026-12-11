import XCTest

// The photo layer on the Explore map, through the real app and the simulator's library.
// Before it, `apple/Tools/sim-photos.sh <UDID>` adds made-up photos near (-27.1, -109.4):
// four "added when taken", three not. The simulator's own sample photos are old, so they
// are all "origin unknown". The tests answer the system's photo question themselves:
// the first allows full access, the second, run after it, refuses.
@MainActor final class PhotoLayerUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func prepare() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .photos)
        // The map opens on the invented spot and the sea west of it, about 60 km across.
        open(south: -27.35, west: -109.85, north: -26.85, east: -109.25)
    }

    /// The area the map opens on (the saved `exploreArea`, given as launch-argument data).
    private func open(south: Double, west: Double, north: Double, east: Double) {
        let area = #"{"south":\#(south),"west":\#(west),"north":\#(north),"east":\#(east)}"#
        let hex = area.utf8.map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-lastTab", "map", "-base", "offline", "-exploreArea", "<\(hex)>"]
    }

    override func tearDownWithError() throws {
        MainActor.assumeIsolated { XCUIApplication().terminate() }
    }

    /// Answers the system's photo question with the first button whose label holds one of
    /// `words`, wherever the alert is drawn.
    private func answer(_ words: [String]) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            for host in [springboard, app] {
                for alert in host.alerts.allElementsBoundByIndex where alert.exists {
                    for b in alert.buttons.allElementsBoundByIndex
                        where words.contains(where: { b.label.localizedCaseInsensitiveContains($0) }) {
                        b.tap()
                        return true
                    }
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        return false
    }

    private func openCardAndSwitchOn() {
        prepare()
        app.launch()
        let button = app.buttons["photos.layerButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        button.tap()
        let toggle = app.switches["photos.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["photos.status.access"].exists)
        XCTAssertEqual(app.staticTexts["photos.status.access"].label, "Not asked yet",
                       "nothing was asked at launch")
        capture("Photo card before access")
        // The switch itself, at the trailing end of its row.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    private func number(_ id: String) -> Int {
        let s = app.staticTexts[id].label.filter(\.isNumber)
        return Int(s) ?? -1
    }

    func test1AllowedTheLayerShowsDotsAndTheStatusCounts() throws {
        openCardAndSwitchOn()
        XCTAssertTrue(answer(["Full Access", "Allow Access to All", "Allow All"]),
                      "the system asked when the switch was pressed")
        // A second confirmation, where the system shows one.
        _ = answer(["Allow Full Access", "Allow"])
        let established = app.staticTexts["photos.status.established"]
        XCTAssertTrue(established.waitForExistence(timeout: 60))
        XCTAssertEqual(app.staticTexts["photos.status.access"].label, "All photos")
        let read = number("photos.status.read"), located = number("photos.status.located")
        let own = number("photos.status.established"), unknown = number("photos.status.unknown")
        print("photo status: read \(read), located \(located), added when taken \(own), unknown \(unknown), "
              + "days \(app.staticTexts["photos.status.range"].label)")
        XCTAssertGreaterThanOrEqual(own, 4, "run apple/Tools/sim-photos.sh on this simulator first")
        XCTAssertGreaterThanOrEqual(unknown, 3)
        XCTAssertGreaterThanOrEqual(located, 5)
        XCTAssertGreaterThanOrEqual(read, own + unknown)
        XCTAssertEqual(app.switches["photos.toggle"].value as? String, "1")
        capture("Photo card with the status")

        app.buttons["photos.close"].tap()
        XCTAssertFalse(app.switches["photos.toggle"].exists)
        XCTAssertEqual(app.buttons["photos.layerButton"].value as? String, "shown")
        sleep(3)
        capture("Photo dots, about 60 km across")
        // Off: the dots go, the reading stays for the next time it is on.
        app.buttons["photos.layerButton"].tap()
        app.switches["photos.toggle"].coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(app.switches["photos.toggle"].value as? String, "0")
        app.buttons["photos.close"].tap()
        XCTAssertEqual(app.buttons["photos.layerButton"].value as? String, "hidden")
        sleep(2)
        capture("Photo layer switched off")

        // Close in, about 8 km across: single dots, filled and grey apart. Access is
        // already given, so the switch asks nothing.
        app.terminate()
        open(south: -27.15, west: -109.59, north: -27.03, east: -109.47)
        app.launch()
        XCTAssertTrue(app.buttons["photos.layerButton"].waitForExistence(timeout: 20))
        app.buttons["photos.layerButton"].tap()
        app.switches["photos.toggle"].coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["photos.status.established"].waitForExistence(timeout: 60))
        XCTAssertFalse(springboard.alerts.firstMatch.exists)
        app.buttons["photos.close"].tap()
        sleep(3)
        capture("Photo dots, about 8 km across")
    }

    func test2DeniedThereIsNoLayerAndTheCardSaysHowToAllowIt() throws {
        openCardAndSwitchOn()
        XCTAssertTrue(answer(["Don’t Allow", "Don't Allow"]))
        let access = app.staticTexts["photos.status.access"]
        XCTAssertTrue(access.waitForExistence(timeout: 10))
        let denied = NSPredicate(format: "label == 'Not allowed'")
        expectation(for: denied, evaluatedWith: access)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(app.switches["photos.toggle"].value as? String, "0")
        XCTAssertFalse(app.staticTexts["photos.status.read"].exists)
        XCTAssertTrue(app.buttons["photos.settings"].exists)
        XCTAssertEqual(app.buttons["photos.layerButton"].value as? String, "hidden")
        capture("Photo access denied")
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
