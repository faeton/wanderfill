import UIKit
import XCTest

/// A revised KML over a trip already on the phone: the preview's sections, Save keeping
/// Done and the owner's day, Cancel changing nothing; and the toolbar menu's paste and
/// share. Made-up stops near -27.1, -109.4.
@MainActor final class RideReplanUITests: XCTestCase {
    private let app = XCUIApplication()

    private static func placemark(_ name: String, _ id: Int, _ lon: Double, _ stop: Int, _ total: Int, _ extra: String = "") -> String {
        """
        <Placemark><name>\(name)</name><description>Test (серия 68), id \(id)
        остановка \(stop) из \(total)\(extra.isEmpty ? "" : "\n" + extra)</description><Point><coordinates>\(lon),-27.1,0</coordinates></Point></Placemark>
        """
    }
    private static func kml(_ marks: [String]) -> String {
        "<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document><name>Test ride</name>\(marks.joined())</Document></kml>"
    }
    private let trip = kml([placemark("Upper terrace", 201, -109.40, 1, 3), placemark("Old quarry", 202, -109.41, 2, 3),
                            placemark("Coast cave", 203, -109.42, 3, 3)])
    /// Renames stop 1, keeps stop 2, drops the cave, adds a lava tube the file puts on day 2.
    private let revision = kml([placemark("Upper terrace viewpoint", 201, -109.40, 1, 3), placemark("Old quarry", 202, -109.41, 2, 3),
                                placemark("Lava tube", 204, -109.43, 3, 3, "день 2")])
    /// Drops the quarry: previewed, then cancelled.
    private let second = kml([placemark("Upper terrace viewpoint", 201, -109.40, 1, 2), placemark("Lava tube", 204, -109.43, 2, 2, "day 2")])

    private func launch(id: String, revision: String? = nil, arguments: [String] = []) {
        app.launchArguments = ["-ride", "-rideUITest"] + arguments
        app.launchEnvironment = ["RIDE_TEST_ID": id, "RIDE_TEST_KML": trip]
        if let revision { app.launchEnvironment["RIDE_TEST_REVISION"] = revision }
        app.launch()
    }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The launch-environment fixtures are simulator-only.")
        #endif
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }
    override func tearDownWithError() throws {
        MainActor.assumeIsolated { XCUIApplication().terminate() }
    }

    func testRevisedPlanKeepsDoneAndDayOnSaveAndCancelChangesNothing() throws {
        let id = UUID().uuidString
        launch(id: id)
        XCTAssertTrue(app.staticTexts["3 places · 3 stops"].waitForExistence(timeout: 15))
        openStop(1); app.segmentedControls["ride.progress"].buttons["Done"].tap(); app.buttons["Close"].tap()
        openStop(2); app.segmentedControls["ride.assignDay"].buttons["Tomorrow"].tap(); app.buttons["Close"].tap()
        app.terminate()

        launch(id: id, revision: revision)
        XCTAssertTrue(element("ride.preview.counts").waitForExistence(timeout: 15))
        XCTAssertEqual(element("ride.preview.counts").label, "1 new · 1 changed · 1 gone · 1 unchanged")
        let changed = element("ride.preview.changed.1")
        XCTAssertTrue(changed.label.contains("Renamed from “Upper terrace”"), changed.label)
        XCTAssertTrue(changed.label.contains("Done, kept"), changed.label)
        let added = element("ride.preview.new.3")
        XCTAssertTrue(added.label.contains("Lava tube") && added.label.contains("Tomorrow, from the file"), added.label)
        XCTAssertTrue(element("ride.preview.gone.3").label.contains("Coast cave"))
        capture("Revised plan preview, top")
        let same = element("ride.preview.same.2")
        for _ in 0..<4 where !same.exists { app.swipeUp() }
        XCTAssertTrue(same.label.contains("Tomorrow, your choice"), same.label)
        capture("Revised plan preview, scrolled")
        app.buttons["ride.preview.save"].tap()

        XCTAssertTrue(app.staticTexts["3 places · 3 stops"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["ride.stop.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ride.stop.1"].label.contains("Upper terrace viewpoint"))
        XCTAssertTrue(app.buttons["ride.stop.1"].label.contains("Done"))
        XCTAssertFalse(app.buttons["ride.stop.3"].exists, "the lava tube is on day 2")
        app.segmentedControls["ride.day"].buttons["Tomorrow"].tap()
        XCTAssertTrue(app.buttons["ride.stop.2"].waitForExistence(timeout: 5), "the quarry kept the owner's day")
        XCTAssertTrue(app.buttons["ride.stop.3"].exists)
        capture("Tomorrow after the revision")
        app.terminate()

        launch(id: id, revision: second, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        XCTAssertTrue(element("ride.preview.counts").waitForExistence(timeout: 15))
        XCTAssertEqual(element("ride.preview.counts").label, "0 new · 0 changed · 1 gone · 2 unchanged")
        capture("Second revision preview, large text")
        app.buttons["ride.preview.cancel"].tap()
        XCTAssertFalse(element("ride.preview.counts").waitForExistence(timeout: 2))
        app.terminate()

        launch(id: id)
        XCTAssertTrue(app.staticTexts["3 places · 3 stops"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["ride.stop.1"].label.contains("Done"))
        app.segmentedControls["ride.day"].buttons["Tomorrow"].tap()
        XCTAssertTrue(app.buttons["ride.stop.2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ride.stop.2"].label.contains("Old quarry"))
    }

    func testPasteIntoThePreviewAndShareTheStatus() throws {
        launch(id: UUID().uuidString)
        XCTAssertTrue(app.staticTexts["3 places · 3 stops"].waitForExistence(timeout: 15))
        UIPasteboard.general.string = "Here is the plan:\n```xml\n" + revision + "\n```"
        app.buttons["ride.fileMenu"].tap()
        capture("Trip file menu")
        let paste = app.buttons["ride.pasteKML"].exists ? app.buttons["ride.pasteKML"] : app.buttons["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        XCTAssertTrue(element("ride.preview.counts").waitForExistence(timeout: 10))
        XCTAssertEqual(element("ride.preview.counts").label, "1 new · 1 changed · 1 gone · 1 unchanged")
        app.buttons["ride.preview.cancel"].tap()

        UIPasteboard.general.string = "not a plan"
        app.buttons["ride.fileMenu"].tap()
        (app.buttons["ride.pasteKML"].exists ? app.buttons["ride.pasteKML"] : app.buttons["Paste"]).tap()
        XCTAssertTrue(app.alerts["Trips"].waitForExistence(timeout: 5))
        app.alerts["Trips"].buttons["OK"].tap()

        app.buttons["ride.fileMenu"].tap()
        app.buttons["ride.shareStatus"].tap()
        let sheet = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        _ = app.otherElements["ActivityListView"].waitForExistence(timeout: 8) || sheet.otherElements["ActivityListView"].exists
        sleep(1)
        capture("Share trip status")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func openStop(_ order: Int) {
        let row = app.buttons["ride.stop.\(order)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let control = app.buttons["ride.start"]
        for _ in 0..<4 {
            if row.isHittable && row.frame.maxY < control.frame.minY - 15 { break }
            app.collectionViews.firstMatch.swipeUp()
        }
        row.tap()
        XCTAssertTrue(app.segmentedControls["ride.assignDay"].waitForExistence(timeout: 5))
    }
}
