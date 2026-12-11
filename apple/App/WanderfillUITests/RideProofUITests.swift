import CoreGraphics
import CoreLocation
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// Proof photos on a stop: attach, tick the notes, see "Proof ready", relaunch, remove.
/// The real-picker test needs `apple/Tools/ride-proof-media.sh <UDID>` run just before it.
@MainActor final class RideProofUITests: XCTestCase {
    private let app = XCUIApplication()
    private let place = "nm:68:999"
    private let tripID = UUID().uuidString
    /// The state's label: a text and its seal share the identifier, so the first of them
    /// (an ambiguous query is never hittable, and `reveal` would scroll past it).
    private var ready: XCUIElement { app.descendants(matching: .any).matching(identifier: "ride.proof.ready.\(place)").firstMatch }

    private func prepare(feed: Bool = false, largestText: Bool = false) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Made-up pictures and stops are simulator-only.")
        #endif
        continueAfterFailure = false
        app.launchArguments = ["-ride", "-rideUITest"]
        if feed {
            app.launchArguments.append("-rideProofFeed")
            app.launchEnvironment["RIDE_PROOF_FEED"] = [
                jpeg(time: "2026:12:10 14:02:05", zone: "-05:00", latitude: -27.1003, longitude: -109.4),
                jpeg(time: "2026:12:10 14:01:05", zone: nil, latitude: nil, longitude: nil),
            ].map { $0.base64EncodedString() }.joined(separator: "\n")
        }
        if largestText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launchEnvironment["RIDE_TEST_ID"] = tripID
        app.launchEnvironment["RIDE_TEST_KML"] = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Test ride</name>
        <Placemark><name>Test stop</name><description>Test (серия 68), id 999
        Ticket at the gate; stay on the path.
        остановка 1 из 1</description><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
        </Document></kml>
        """
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["ride.stop.1"].waitForExistence(timeout: 15))
    }
    override func tearDownWithError() throws {
        #if targetEnvironment(simulator)
        MainActor.assumeIsolated {
            XCUIApplication().terminate(); XCUIDevice.shared.orientation = .portrait
        }
        #endif
    }

    /// The whole path through the system picker, as the owner will use it.
    func testAttachThroughSystemPickerTickRelaunchAndRemove() throws {
        try prepare()
        openStop()
        reveal(app.buttons["ride.proof.attach.\(place)"]).tap()
        capture("System picker open")
        // The picker runs in its own process; its grid cells are images named
        // 'PXGGridLayout-Info', labelled "Photo, <day month[ year]>, <time taken>", sorted by
        // the time taken, most recent first (iOS 27.2). Other made-up photos (sim-photos.sh)
        // are taken "now" too, one of them read hours ahead, so the order alone does not say
        // which are ours: ride-proof-media.sh stamps its two a year ahead, and the label then
        // carries that year. The first two cells with a year after this one are this run's.
        let images = app.images.matching(identifier: "PXGGridLayout-Info")
        guard images.firstMatch.waitForExistence(timeout: 20) else {
            dump("No picture in the picker"); XCTFail("The picker showed no picture; run ride-proof-media.sh first"); return
        }
        let thisYear = Calendar.current.component(.year, from: Date())
        let later = (thisYear + 1...thisYear + 2).map(String.init)
        let cells = images.allElementsBoundByIndex
        RideUI.note(cells.map(\.label).joined(separator: "\n"), "Picker cells", in: self)
        let ours = cells.filter { cell in cell.label.hasPrefix("Photo, ") && later.contains { cell.label.contains($0) } }
        guard ours.count >= 2 else {
            dump("Pictures of ride-proof-media.sh not in the picker")
            XCTFail("the picker shows no two pictures dated after \(thisYear); run ride-proof-media.sh first: \(cells.map(\.label))")
            return
        }
        ours[0].tap()
        ours[1].tap()
        capture("Two pictures selected")
        // The picker's confirm button is a checkmark labelled "Done" with the identifier "Add"
        // (iOS 27.2). The label alone would also match the stop's Done segment behind it.
        let done = app.buttons.matching(identifier: "Add").firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        checkBothAttached()
        tickAndCheckReady()
        relaunchAndRemove()
    }

    /// The same path with the picker's results fed in, so it runs on any simulator library.
    func testAttachedPicturesTickRelaunchAndRemove() throws {
        try prepare(feed: true)
        openStop()
        reveal(app.buttons["ride.proof.feed.\(place)"]).tap()
        checkBothAttached()
        tickAndCheckReady()
        relaunchAndRemove()
    }

    /// The largest accessibility text: the thumbnails, facts and switch still fit. Skipped,
    /// with a screenshot, while the trip controls cover the whole stop list at that size on
    /// an iPhone 18 Pro (the layout's to fix); RideProofRenderTests covers the rows meanwhile.
    func testLargestTextKeepsFactsAndControls() throws {
        try prepare(feed: true, largestText: true)
        if !scrollToRow() {
            capture("Stop list covered by the trip controls")
            throw XCTSkip("At this text size the trip controls cover the stop list, so no stop can be opened; "
                          + "the rows themselves are rendered at the largest size by RideProofRenderTests.")
        }
        openStop()
        reveal(app.buttons["ride.proof.feed.\(place)"]).tap()
        XCTAssertTrue(app.images["ride.proof.photo"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.images.matching(identifier: "ride.proof.photo").count, 2)
        reveal(app.images.matching(identifier: "ride.proof.photo").element(boundBy: 0))
        capture("Proof photos at the largest text size")
        let toggle = reveal(app.switches["ride.proof.conditions.\(place)"])
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        tapSwitch(toggle)
        XCTAssertTrue(reveal(ready).exists)
        capture("Proof ready at the largest text size")
    }

    /// A revised import with other access notes for the same place: the pictures stay, the
    /// tick is no longer given, the state and the badge fall back, and ticking again holds.
    func testChangedNotesTakeTheTickBack() throws {
        try prepare(feed: true)
        openStop()
        reveal(app.buttons["ride.proof.feed.\(place)"]).tap()
        XCTAssertTrue(app.images.matching(identifier: "ride.proof.photo").element(boundBy: 1).waitForExistence(timeout: 20))
        tickAndCheckReady()
        app.terminate()
        app.launchEnvironment["RIDE_TEST_REVISION"] = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Test ride</name>
        <Placemark><name>Test stop</name><description>Test (серия 68), id 999
        Guide required; book at the ranger post the day before.
        остановка 1 из 1</description><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
        </Document></kml>
        """
        app.launch()
        let save = app.buttons["ride.preview.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        save.tap()
        XCTAssertTrue(app.buttons["ride.stop.1"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["ride.stop.1"].label.contains("Proof partial"), app.buttons["ride.stop.1"].label)
        openStop()
        let changed = reveal(app.descendants(matching: .any)["ride.proof.notesChanged.\(place)"])
        XCTAssertTrue(changed.exists)
        XCTAssertTrue(changed.label.hasPrefix("The notes changed since you ticked them ("), changed.label)
        let toggle = app.switches["ride.proof.conditions.\(place)"]
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertTrue(reveal(app.descendants(matching: .any)["ride.proof.partial.\(place)"]).exists)
        XCTAssertFalse(ready.exists)
        // The pictures stay: the row's "Proof partial" needs one (a stale tick alone is no proof),
        // and the list keeps at least the nearer row in its hierarchy.
        XCTAssertGreaterThanOrEqual(app.images.matching(identifier: "ride.proof.photo").count, 1)
        capture("Notes changed since the tick")
        tapSwitch(reveal(toggle))
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["ride.proof.notesChanged.\(place)"].exists)
        capture("Ticked again for the new notes")
    }

    private func checkBothAttached() {
        let photos = app.images.matching(identifier: "ride.proof.photo")
        if !photos.element(boundBy: 1).waitForExistence(timeout: 30) {
            dump("Pictures not attached"); XCTFail("two pictures attached"); return
        }
        capture("Two proof photos with their facts")
        let labels = (0..<photos.count).map { photos.element(boundBy: $0).label }
        XCTAssertEqual(labels.filter { $0.contains("33\u{00A0}m from the pin") }.count, 1, "\(labels)")
        XCTAssertEqual(labels.filter { $0.contains("no location in this picture") }.count, 1, "\(labels)")
        XCTAssertTrue(reveal(app.descendants(matching: .any)["ride.proof.partial.\(place)"]).exists)
        XCTAssertFalse(ready.exists)
    }
    private func tickAndCheckReady() {
        let toggle = reveal(app.switches["ride.proof.conditions.\(place)"])
        tapSwitch(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        XCTAssertTrue(reveal(app.descendants(matching: .any)["ride.proof.footer"]).exists)
        capture("Proof ready")
        app.buttons["Close"].tap()
        // Proof is not Done: the row is still To go (a To go row carries no word; Done and Later do).
        let rowLabel = app.buttons["ride.stop.1"].label
        XCTAssertFalse(rowLabel.contains("Done") || rowLabel.contains("Later"), rowLabel)
        XCTAssertTrue(app.buttons["ride.stop.1"].label.contains("Proof ready"), app.buttons["ride.stop.1"].label)
        capture("Stop row with its proof badge")
    }
    private func relaunchAndRemove() {
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["ride.stop.1"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["ride.stop.1"].label.contains("Proof ready"))
        openStop()
        // Both pictures kept: counted with the second in view, as the sheet's list makes and
        // drops its rows as they scroll (scrolled on to Proof ready, the first is dropped).
        let photos = app.images.matching(identifier: "ride.proof.photo")
        XCTAssertTrue(reveal(photos.element(boundBy: 1)).exists, "the second picture after relaunch")
        XCTAssertEqual(photos.count, 2)
        XCTAssertTrue(reveal(ready).exists)
        capture("Proof ready after relaunch")
        // The last one: the first may sit under the sheet's navigation bar.
        let removes = app.buttons.matching(identifier: "ride.proof.remove")
        reveal(removes.element(boundBy: removes.count - 1)).tap()
        let confirm = app.buttons["Remove"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture("Remove confirmation")
        confirm.tap()
        let one = NSPredicate(format: "count == 1")
        expectation(for: one, evaluatedWith: app.images.matching(identifier: "ride.proof.photo"))
        waitForExpectations(timeout: 5)
        XCTAssertTrue(ready.exists, "one photo and the tick are still ready")
        capture("One photo left")
    }

    /// Taps the switch itself, at the trailing end, not its label.
    private func tapSwitch(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        if inner.exists { inner.tap() } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
    }
    private func openStop() {
        XCTAssertTrue(scrollToRow(), "the first stop's row can be reached")
        app.buttons["ride.stop.1"].tap()
        XCTAssertTrue(app.segmentedControls["ride.assignDay"].waitForExistence(timeout: 5))
    }
    /// Drags inside the part of the list the trip controls leave visible, as RideUITests
    /// does with its swipes; true when the first stop's row is clear of the controls.
    private func scrollToRow() -> Bool {
        let row = app.buttons["ride.stop.1"]
        let list = app.collectionViews["ride.list"]
        // The controls bar's top: Start, or what stands in its place (Turn on alerts, Settings).
        func barTop() -> CGFloat {
            ["ride.start", "ride.enableNotifications", "ride.openSettings", "ride.stop"]
                .map { app.buttons[$0] }.first(where: { $0.exists })?.frame.minY ?? list.frame.maxY
        }
        func clear() -> Bool { row.exists && row.isHittable && row.frame.maxY < barTop() - 15 }
        for _ in 0..<6 where !clear() {
            guard min(barTop(), list.frame.maxY) - list.frame.minY > 60 else { break }
            // Toward the row: back up when it is above the list's top, on down otherwise.
            RideUI.scrollList(app, up: !(row.exists && row.frame.minY < list.frame.minY))
        }
        return clear()
    }
    /// Scrolls the stop's sheet until the element can be tapped, clear of the bottom edge.
    @discardableResult
    private func reveal(_ element: XCUIElement) -> XCUIElement {
        let window = app.windows.firstMatch
        for _ in 0..<8 {
            // Above the sheet's navigation bar or under it (hittable, but a tap lands on the bar): back down.
            let top = sheetTop()
            if element.exists && element.frame.minY < top {
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                    .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
                continue
            }
            if element.exists && element.isHittable && element.frame.maxY < window.frame.maxY - 60 { break }
            // A drag in the lower part of the screen, which the sheet covers: it scrolls the
            // sheet's list (after raising the sheet, if it was at a smaller detent).
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        }
        return element
    }
    /// Where the stop sheet's content starts being tappable: below its navigation bar
    /// ("Stop N", with Close, where the chrome is on top), else below its grabber (the folded
    /// Duo: no bar there, Close is in the system column, and a scrolled sheet has no bar).
    private func sheetTop() -> CGFloat {
        let bar = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Stop '")).firstMatch
        if bar.exists { return bar.frame.maxY + 8 }
        let grabber = app.buttons["Sheet Grabber"]
        return grabber.exists ? grabber.frame.maxY + 8 : app.windows.firstMatch.frame.minY
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func dump(_ name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        capture(name)
    }
    private func jpeg(time: String?, zone: String?, latitude: Double?, longitude: Double?) -> Data {
        let context = CGContext(data: nil, width: 120, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: latitude == nil ? 0.8 : 0.2, green: 0.5, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 90))
        var exif: [CFString: Any] = [:]
        if let time { exif[kCGImagePropertyExifDateTimeOriginal] = time }
        if let zone { exif[kCGImagePropertyExifOffsetTimeOriginal] = zone }
        var properties: [CFString: Any] = [kCGImagePropertyExifDictionary: exif]
        if let latitude, let longitude {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: abs(latitude), kCGImagePropertyGPSLatitudeRef: latitude < 0 ? "S" : "N",
                kCGImagePropertyGPSLongitude: abs(longitude), kCGImagePropertyGPSLongitudeRef: longitude < 0 ? "W" : "E",
            ] as [CFString: Any]
        }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
        _ = CGImageDestinationFinalize(destination)
        return data as Data
    }
}
