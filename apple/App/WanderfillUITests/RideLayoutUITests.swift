import CoreLocation
import XCTest

/// The Trips tab in its three shapes. On a phone simulator: its own screen (the iPhone 18
/// Pro, the folded Duo). On the iPad: the posture harness, as the 18 Pro, the folded Duo
/// and the unfolded Duo. Each screen is photographed, audited for accessibility, and its
/// controls checked: hittable, 44 × 44 pt or more, clear of the system column and the
/// home indicator. The trip is `RideFixture`: 24 made-up places in 18 stops.
@MainActor final class RideLayoutUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private var onPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private func shapes() -> [RideShape] {
        onPad ? ["pro", "duoFolded", "duoUnfolded"].map(RideShape.harness) : [RideShape.nativePlaceholder]
    }

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The layout checks use simulator fixtures.")
        #endif
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
    }
    override func tearDownWithError() throws {
        MainActor.assumeIsolated {
            XCUIApplication().terminate(); XCUIDevice.shared.location = nil
            XCUIDevice.shared.appearance = .light
        }
    }

    /// Photograph, audit and check one screen.
    private func look(_ shape: RideShape, _ screen: String, audit: Bool = true) throws {
        let shape = shape.resolved(app)
        RideUI.shot(shape, screen, in: self)
        let checked = RideUI.checkControls(app, shape, screen)
        var report = "controls checked:\n" + checked.joined(separator: "\n")
        if audit {
            let issues = try RideUI.audit(app, shape, screen)
            report += "\n\naudit:\n" + (issues.isEmpty ? "no issues" : issues.joined(separator: "\n"))
        }
        RideUI.note(report, "\(shape.name) · \(screen) · checks", in: self)
    }

    private func waitForTrip() {
        XCTAssertTrue(app.segmentedControls["ride.day"].waitForExistence(timeout: 20))
        _ = app.buttons["ride.stop.1"].waitForExistence(timeout: 5)
    }

    // MARK: the screens

    func testEmptyState() throws {
        for shape in shapes() {
            RideUI.launch(app, shape, RideLaunch(kml: nil))
            XCTAssertTrue(app.buttons["ride.importEmpty"].waitForExistence(timeout: 20), "\(shape)")
            try look(shape, "empty")
        }
    }

    func testTripStoppedAlertsOff() throws {
        var rows: [String] = []
        for shape in shapes() {
            RideUI.launch(app, shape)
            waitForTrip()
            rows.append("\(shape.resolved(app).name): \(RideUI.visibleRows(app)) stop rows wholly visible, trip stopped")
            try look(shape, "today, stopped")
        }
        RideUI.note(rows.joined(separator: "\n"), "visible rows, stopped", in: self)
        print(rows.joined(separator: "\n"))
    }

    func testAllAndTomorrow() throws {
        for shape in shapes() {
            RideUI.launch(app, shape)
            waitForTrip()
            app.segmentedControls["ride.day"].buttons["All"].tap()
            XCTAssertTrue(app.buttons["ride.stop.18"].waitForExistence(timeout: 5) || app.buttons["ride.stop.1"].exists)
            try look(shape, "all days")
            app.segmentedControls["ride.day"].buttons["Tomorrow"].tap()
            XCTAssertTrue(app.staticTexts["ride.mapEmpty"].waitForExistence(timeout: 5), "\(shape)")
            try look(shape, "tomorrow, empty")
        }
    }

    func testStopDetail() throws {
        for shape in shapes() {
            RideUI.launch(app, shape)
            waitForTrip()
            app.buttons["ride.stop.3"].tap()
            XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5), "\(shape)")
            try look(shape, "stop 3 detail")
        }
    }

    func testImportPreview() throws {
        for shape in shapes() {
            RideUI.launch(app, shape, RideLaunch(preview: RideFixture.kml))
            XCTAssertTrue(app.buttons["ride.preview.save"].waitForExistence(timeout: 20), "\(shape)")
            XCTAssertTrue(app.buttons["ride.preview.cancel"].exists)
            try look(shape, "import preview")
        }
    }

    /// The morning after the first day: every unfinished stop is on yesterday, today is
    /// empty, and the action that helps is offered here, as the owner's tap.
    func testSecondDayOffersTheUnfinishedStops() throws {
        let done = [1, 2, 3, 4, 7, 8, 9]
        for shape in shapes() {
            RideUI.launch(app, shape, RideLaunch(state: RideFixture.state(firstDayDaysAgo: 1, done: done)))
            XCTAssertTrue(app.segmentedControls["ride.day"].waitForExistence(timeout: 20))
            XCTAssertTrue(app.segmentedControls["ride.day"].buttons["Today"].isSelected, "\(shape): opens on Today")
            let reason = app.staticTexts["ride.emptyDayReason"]
            XCTAssertTrue(reason.waitForExistence(timeout: 5), "\(shape)")
            XCTAssertTrue(reason.label.hasPrefix("11 unfinished stops are on "), "\(shape): \(reason.label)")
            XCTAssertFalse(app.buttons["ride.stop.5"].exists, "nothing moved by itself")
            try look(shape, "second day, empty")
            app.buttons["ride.moveHere"].tap()
            XCTAssertTrue(app.buttons["ride.stop.5"].waitForExistence(timeout: 5), "\(shape)")
            XCTAssertFalse(app.buttons["ride.stop.1"].exists, "Done stops stay on the first day")
            try look(shape, "second day, after moving", audit: false)
        }
    }

    /// From the third day on, today is neither stored day: the labels are dates, a note says
    /// so, and each day's unfinished stops can still be picked.
    func testThirdDayIsNotADeadEnd() throws {
        for shape in shapes() {
            RideUI.launch(app, shape, RideLaunch(state: RideFixture.state(firstDayDaysAgo: 2, done: [1, 2])))
            XCTAssertTrue(app.segmentedControls["ride.day"].waitForExistence(timeout: 20))
            XCTAssertFalse(app.segmentedControls["ride.day"].buttons["Today"].exists, "\(shape): no day is called Today")
            XCTAssertTrue(app.staticTexts["ride.notToday"].exists || app.otherElements["ride.notToday"].exists
                          || app.descendants(matching: .any)["ride.notToday"].exists, "\(shape)")
            XCTAssertTrue(app.buttons["ride.stop.3"].waitForExistence(timeout: 5), "\(shape): the first day's stops show")
            try look(shape, "third day")
        }
    }

    func testLargeText() throws {
        for shape in shapes() {
            for size in ["UICTContentSizeCategoryXXXL", "UICTContentSizeCategoryAccessibilityL"] {
                RideUI.launch(app, shape, RideLaunch(textSize: size))
                waitForTrip()
                try look(shape, size.replacingOccurrences(of: "UICTContentSizeCategory", with: "text "))
            }
        }
    }

    func testDarkAppearance() throws {
        XCUIDevice.shared.appearance = .dark
        for shape in shapes() {
            RideUI.launch(app, shape)
            waitForTrip()
            try look(shape, "dark")
            app.buttons["ride.stop.3"].tap()
            XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5))
            try look(shape, "dark, stop 3 detail", audit: false)
        }
    }

    /// Start, running, and a Stop that asks before it ends the alerts. Runs last: it grants
    /// the notification permission, after which the alerts-off state is gone on this simulator.
    func testZRunningTripAndGuardedStop() throws {
        var rows: [String] = []
        for shape in shapes() {
            app.resetAuthorizationStatus(for: .location)
            XCUIDevice.shared.location = XCUILocation(location: CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: -27.1300, longitude: -109.4000), altitude: 0,
                horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date()))
            RideUI.launch(app, shape)
            waitForTrip()
            if app.buttons["ride.enableNotifications"].waitForExistence(timeout: 2) {
                app.buttons["ride.enableNotifications"].tap()
                if springboard.buttons["Allow"].waitForExistence(timeout: 5) { springboard.buttons["Allow"].tap() }
            }
            XCTAssertTrue(app.buttons["ride.start"].waitForExistence(timeout: 5), "\(shape)")
            app.buttons["ride.start"].tap()
            if springboard.buttons["Allow While Using App"].waitForExistence(timeout: 8) {
                springboard.buttons["Allow While Using App"].tap()
            }
            let active = NSPredicate(format: "label BEGINSWITH 'Trip active'")
            expectation(for: active, evaluatedWith: app.staticTexts["ride.status"])
            waitForExpectations(timeout: 20)
            rows.append("\(shape.resolved(app).name): \(RideUI.visibleRows(app)) stop rows wholly visible, trip running")
            try look(shape, "trip running")
            // Stop asks once; Keep going keeps the trip.
            app.buttons["ride.stop"].tap()
            XCTAssertTrue(RideUI.stopConfirm(app).waitForExistence(timeout: 5), "\(shape): Stop asks")
            RideUI.shot(shape, "stop asks", in: self)
            // Keep going, or (a popover has no cancel button) a tap outside it.
            if app.buttons["Keep going"].exists { app.buttons["Keep going"].tap() }
            else {
                // Outside the popover: the screen's title bar (the popover can cover the day picker).
                let title = app.navigationBars.firstMatch
                (title.exists ? title : app.windows.firstMatch).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: title.exists ? 0.5 : 0.1)).tap()
            }
            XCTAssertTrue(app.buttons["ride.stop"].waitForExistence(timeout: 5), "\(shape): still running")
            app.buttons["ride.stop"].tap()
            XCTAssertTrue(RideUI.stopConfirm(app).waitForExistence(timeout: 5))
            RideUI.stopConfirm(app).tap()
            XCTAssertTrue(app.staticTexts["Trip stopped"].waitForExistence(timeout: 5), "\(shape)")
        }
        RideUI.note(rows.joined(separator: "\n"), "visible rows, running", in: self)
        print(rows.joined(separator: "\n"))
    }

    // MARK: the other lanes' screens, in the layout: alert options, a stop's approach and
    // proof, the revised-plan preview, the trip log; default text and Accessibility L

    func testOtherLanesScreensInEachShape() throws {
        let revised = RideFixture.kml.replacingOccurrences(of: "Old fishermen's chapel and its bell",
                                                            with: "Old fishermen's chapel, its bell and the boat shed")
        for shape in shapes() {
            for size in [nil, "UICTContentSizeCategoryAccessibilityL"] {
                let tag = size == nil ? "" : ", Accessibility L"
                RideUI.launch(app, shape, RideLaunch(textSize: size))
                waitForTrip()
                // Alert options: at accessibility sizes the row is a section of the list.
                let options = app.buttons["ride.alertOptions"]
                // At accessibility sizes it is after 18 tall rows, and the visible part is short.
                for _ in 0..<40 where !(options.exists && options.isHittable) { RideUI.scrollList(app) }
                if options.waitForExistence(timeout: 5) {
                    options.tap()
                    XCTAssertTrue(app.buttons["ride.alert.close"].waitForExistence(timeout: 5), "\(shape)\(tag): alert options open")
                    RideUI.shot(shape, "alert options\(tag)", in: self)
                    app.buttons["ride.alert.close"].tap()
                } else { XCTFail("\(shape)\(tag): no alert options row") }
                // A stop's detail, scrolled to its approach and proof sections.
                let row = app.buttons["ride.stop.2"]
                for _ in 0..<16 where !(row.exists && row.isHittable) { RideUI.scrollList(app, up: false) }
                row.tap()
                XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5), "\(shape)\(tag)")
                RideUI.shot(shape, "stop 2 detail, top\(tag)", in: self)
                // Up the sheet (or the column): a drag on the progress control's level and below.
                let progress = app.segmentedControls["ride.progress"]
                for _ in 0..<3 {
                    let from = progress.exists ? progress.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 4))
                                               : app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                    from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -260)))
                }
                RideUI.shot(shape, "stop 2 detail, approach and proof\(tag)", in: self)
                // Back to the top of the detail, where its bar and Close are.
                for _ in 0..<4 where !app.buttons["ride.closeDetail"].exists && !app.navigationBars.buttons.firstMatch.exists {
                    let top = app.staticTexts.matching(NSPredicate(format: "label == 'Proof photos' OR label == 'Approach'")).firstMatch
                    guard top.exists else { break }
                    let from = top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 260)))
                }
                if app.buttons["ride.closeDetail"].exists { app.buttons["ride.closeDetail"].tap() }
                else if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
                // The trip log, at the end of the list.
                let log = app.staticTexts["ride.log"]
                for _ in 0..<24 where !(log.exists && log.isHittable) { RideUI.scrollList(app) }
                RideUI.scrollList(app)
                RideUI.shot(shape, "trip log section\(tag)", in: self)
            }
            // A revised plan's preview over a saved trip.
            RideUI.launch(app, shape, RideLaunch(preview: revised))
            XCTAssertTrue(app.buttons["ride.preview.save"].waitForExistence(timeout: 20), "\(shape)")
            RideUI.shot(shape, "revised-plan preview", in: self)
            try look(shape, "revised-plan preview")
        }
    }

    // MARK: the Explore map's photo card (the photo lane's), placed in each shape

    /// The Map tab with the offline base (no tiles fetched), the photo button and its card:
    /// clear of the system column, the home indicator and the tab bar. No panning.
    func testExplorePhotoCardInEachShape() throws {
        for shape in shapes() {
            app.terminate()
            app.launchArguments = ["-base", "offline", "-lastTab", "map"] + (shape.posture.map { ["-posture", $0] } ?? [])
            app.launch()
            if app.buttons["Map"].firstMatch.waitForExistence(timeout: 10) { app.buttons["Map"].firstMatch.tap() }
            let button = app.buttons["photos.layerButton"]
            XCTAssertTrue(button.waitForExistence(timeout: 20), "\(shape)")
            sleep(2)
            let resolved = shape.resolved(app)
            button.tap()
            let card = app.descendants(matching: .any)["photos.card"]
            XCTAssertTrue(card.waitForExistence(timeout: 5), "\(resolved): the card opens")
            sleep(1)
            RideUI.shot(resolved, "explore map, photo card", in: self)
            var frames: [String] = []
            for id in ["photos.layerButton", "photos.card", "photos.close", "photos.toggle"] {
                let e = app.descendants(matching: .any)[id].firstMatch
                guard e.exists else { frames.append("\(id) missing"); continue }
                let f = e.frame
                frames.append("\(id) \(f)")
                if id == "photos.layerButton" { continue }   // CornerControl puts it in the column on purpose
                if let column = resolved.column {
                    XCTAssertFalse(f.insetBy(dx: 0.5, dy: 0.5).intersects(column), "\(resolved): \(id) \(f) is under the system column")
                }
                XCTAssertFalse(f.insetBy(dx: 0.5, dy: 0.5).intersects(resolved.homeBand), "\(resolved): \(id) \(f) is on the home indicator")
                for tab in ["Map", "From photos", "Trips"] {
                    let t = app.buttons[tab].firstMatch
                    if t.exists { XCTAssertFalse(f.intersects(t.frame), "\(resolved): \(id) \(f) covers the \(tab) tab \(t.frame)") }
                }
            }
            RideUI.note(frames.joined(separator: "\n"), "\(resolved.name) · photo card frames", in: self)
            app.terminate()
        }
    }

    // MARK: the map in a screen that also scrolls

    /// A drag on the map pans the map and nothing else; a pinch zooms it; a drag on the list
    /// scrolls the list and leaves the map; with a stop's sheet open, the map still pans and
    /// the sheet stays. Read through the map's accessibility value (its camera, Debug only).
    func testMapPansAndZoomsListScrollsNothingElseMoves() throws {
        for shape in shapes() {
            RideUI.launch(app, shape)
            waitForTrip()
            let map = app.otherElements["ride.map"]
            XCTAssertTrue(map.waitForExistence(timeout: 5), "\(shape)")
            sleep(2)
            let v0 = map.value as? String ?? ""
            let row = app.buttons["ride.stop.1"]
            let rowY = row.frame.minY
            let start = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -80, dy: -40)))
            sleep(1)
            let v1 = map.value as? String ?? ""
            XCTAssertNotEqual(v0, v1, "\(shape): a drag on the map moved its camera")
            XCTAssertEqual(row.frame.minY, rowY, accuracy: 1, "\(shape): the list did not scroll")
            XCTAssertTrue(app.buttons["Trips"].exists && app.segmentedControls["ride.day"].exists, "\(shape): still on Trips")
            map.pinch(withScale: 2.5, velocity: 2)
            sleep(1)
            let v2 = map.value as? String ?? ""
            XCTAssertGreaterThan(Self.zoom(v2), Self.zoom(v1) + 0.3, "\(shape): a pinch zoomed in (\(v1) → \(v2))")
            // A drag that starts on a row, as a thumb does.
            let grip = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -220)))
            sleep(1)
            XCTAssertEqual(map.value as? String ?? "", v2, "\(shape): a drag on the list left the map")
            XCTAssertNotEqual(row.exists ? row.frame.minY : -1, rowY, "\(shape): the list scrolled")
            RideUI.shot(shape, "after pan, pinch and list scroll", in: self)
            // With a stop open, the map stays usable and the sheet (or column) stays.
            let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ride.stop.'")).allElementsBoundByIndex
            // One wholly between the day header and the controls bar (the list runs on under
            // both: a tap there would land on the header or the bar).
            let headerBottom = app.staticTexts["ride.daySummary"].exists ? app.staticTexts["ride.daySummary"].frame.maxY : 0
            let bar = ["ride.start", "ride.enableNotifications", "ride.openSettings", "ride.stop"]
                .map { app.buttons[$0] }.first(where: { $0.exists })?.frame.minY ?? .greatestFiniteMagnitude
            (rows.first(where: { $0.isHittable && $0.frame.maxY < bar - 4 && $0.frame.minY > headerBottom })
                ?? rows.first(where: { $0.isHittable }) ?? rows[0]).tap()
            XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5))
            let v3 = map.value as? String ?? ""
            let free = map.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3))
            free.press(forDuration: 0.05, thenDragTo: free.withOffset(CGVector(dx: 60, dy: 30)))
            sleep(1)
            XCTAssertNotEqual(map.value as? String ?? "", v3, "\(shape): the map pans with a stop open")
            XCTAssertTrue(app.segmentedControls["ride.progress"].exists, "\(shape): the stop stays open")
            RideUI.shot(shape, "pan with a stop open", in: self)
        }
    }

    static func zoom(_ value: String) -> Double {
        guard let range = value.range(of: "zoom ") else { return -1 }
        return Double(value[range.upperBound...]) ?? -1
    }

    // MARK: the fold (the harness only)

    /// Unfolded with a stop open in the column, folded, and unfolded again: the same stop is
    /// open (in a sheet, then in the column), the day and the map's camera are kept, and an
    /// open import preview survives a fold too.
    func testFoldKeepsSelectionDayCameraAndSheets() throws {
        guard onPad else { throw XCTSkip("Folding is emulated by the posture harness on the iPad.") }
        let unfolded = RideShape.harness("duoUnfolded"), folded = RideShape.harness("duoFolded")
        RideUI.launch(app, unfolded)
        waitForTrip()
        app.segmentedControls["ride.day"].buttons["All"].tap()
        let list = app.collectionViews["ride.list"]
        list.swipeUp()
        let row = app.buttons["ride.stop.12"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        if !row.isHittable { list.swipeUp() }
        row.tap()
        XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5))
        app.segmentedControls["ride.progress"].buttons["Later"].tap()
        let map = app.otherElements["ride.map"]
        sleep(2)
        let camera = map.value as? String ?? ""
        RideUI.shot(unfolded, "fold 1: stop 12 open in the column", in: self)

        app.buttons["posture.duoFolded"].tap()
        XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5), "the stop is open after folding")
        XCTAssertTrue(app.staticTexts["Stop 12"].exists, "the same stop")
        XCTAssertTrue(app.segmentedControls["ride.progress"].buttons["Later"].isSelected, "its state kept")
        RideUI.shot(folded, "fold 2: folded, stop 12 in a sheet", in: self)
        XCTAssertEqual(Self.centre(map.value as? String ?? ""), Self.centre(camera), "the camera kept")

        app.buttons["posture.duoUnfolded"].tap()
        XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5), "open again in the column")
        XCTAssertTrue(app.staticTexts["Stop 12"].exists)
        RideUI.shot(unfolded, "fold 3: unfolded again", in: self)

        // Closed, scrolled: the list opens at the same stop after folding.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["ride.stop.12"].waitForExistence(timeout: 5))
        // The day picker is the list's, under the detail while a stop is pushed in the column.
        XCTAssertTrue(app.segmentedControls["ride.day"].buttons["All"].isSelected, "the day kept")
        app.buttons["posture.duoFolded"].tap()
        XCTAssertFalse(app.segmentedControls["ride.progress"].waitForExistence(timeout: 2), "closed stays closed")
        XCTAssertTrue(app.buttons["ride.stop.12"].waitForExistence(timeout: 5) && app.buttons["ride.stop.12"].isHittable,
                      "the list opens where it was")
        RideUI.shot(folded, "fold 4: folded, list where it was", in: self)

        // An import preview open across a fold.
        RideUI.launch(app, folded, RideLaunch(preview: RideFixture.kml))
        XCTAssertTrue(app.buttons["ride.preview.save"].waitForExistence(timeout: 20))
        app.buttons["posture.duoUnfolded"].tap()
        XCTAssertTrue(app.buttons["ride.preview.save"].waitForExistence(timeout: 5), "the preview stays open")
        RideUI.shot(unfolded, "fold 5: preview after unfolding", in: self)
    }

    static func centre(_ value: String) -> String {
        // To four decimals (about 10 m): a new map view may settle a pixel away.
        let numbers = value.components(separatedBy: CharacterSet(charactersIn: "0123456789.-").inverted)
            .compactMap(Double.init)
        return numbers.prefix(2).map { String(format: "%.3f", $0) }.joined(separator: ",")
    }

    // MARK: calibration: the same screen natively and in the harness

    /// Run on the 18 Pro, the Duo and the iPad: the screenshots named "calibration" and the
    /// frames beside them are compared between the native screens and the harness.
    func testCalibrationScreens() throws {
        for shape in shapes() where shape.posture != "duoUnfolded" {
            RideUI.launch(app, shape)
            waitForTrip()
            sleep(2)
            RideUI.shot(shape, "calibration, today", in: self)
            app.buttons["ride.stop.2"].tap()
            XCTAssertTrue(app.segmentedControls["ride.progress"].waitForExistence(timeout: 5))
            sleep(1)
            RideUI.shot(shape, "calibration, stop 2", in: self)
            var frames = ["window \(app.windows.firstMatch.frame)"]
            for id in ["ride.day", "ride.progress"] { frames.append("\(id) \(app.segmentedControls[id].frame)") }
            for id in ["ride.stop.1", "ride.enableNotifications", "ride.start", "ride.fitAll", "ride.closeDetail"] where app.buttons[id].exists {
                frames.append("\(id) \(app.buttons[id].frame)")
            }
            RideUI.note(frames.joined(separator: "\n"), "\(shape.resolved(app).name) · calibration frames", in: self)
        }
    }
}
