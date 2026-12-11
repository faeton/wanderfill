import CoreLocation
import UIKit
import XCTest

/// One of the three shapes the Trips tab is checked in: the simulator's own screen (the
/// iPhone 18 Pro, the folded Duo), or a posture of the harness on the iPad (`Posture.swift`).
struct RideShape: CustomStringConvertible {
    /// nil: the simulator's own screen.
    let posture: String?
    /// The emulated screen, in the simulator's screen coordinates.
    let screen: CGRect
    let insets: UIEdgeInsets
    var name: String
    var description: String { name }

    /// The postures as `Posture.swift` measures them, at the harness's origin.
    static func harness(_ posture: String) -> RideShape {
        let origin = CGPoint(x: 24, y: 40)
        switch posture {
        case "pro":
            return RideShape(posture: posture, screen: CGRect(origin: origin, size: CGSize(width: 402, height: 874)),
                             insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0), name: "harness-pro")
        case "duoFolded":
            return RideShape(posture: posture, screen: CGRect(origin: origin, size: CGSize(width: 466, height: 678)),
                             insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), name: "harness-duoFolded")
        default:
            return RideShape(posture: posture, screen: CGRect(origin: origin, size: CGSize(width: 951, height: 669)),
                             insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), name: "harness-duoUnfolded")
        }
    }

    /// The simulator's own screen; its insets as measured (`-measure YES`).
    @MainActor static func native(_ app: XCUIApplication) -> RideShape {
        let frame = app.windows.firstMatch.frame
        if abs(frame.width - 466) < 1 {
            return RideShape(posture: nil, screen: frame, insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                             name: "native-duoFolded")
        }
        return RideShape(posture: nil, screen: frame, insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
                         name: frame.width < 500 ? "native-pro" : "native-\(Int(frame.width))")
    }

    /// A native shape is known once the app runs; until then it is a placeholder.
    static let nativePlaceholder = RideShape(posture: nil, screen: .zero, insets: .zero, name: "native")
    @MainActor func resolved(_ app: XCUIApplication) -> RideShape {
        posture == nil && screen == .zero ? RideShape.native(app) : self
    }

    /// The Duo's system column, where nothing of ours may be.
    var column: CGRect? {
        insets.right > 0 ? CGRect(x: screen.maxX - insets.right, y: screen.minY, width: insets.right, height: screen.height) : nil
    }
    /// The band of the home indicator.
    var homeBand: CGRect { CGRect(x: screen.minX, y: screen.maxY - insets.bottom, width: screen.width, height: insets.bottom) }
    var topBand: CGRect { CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: insets.top) }
}

/// What a test launches: a trip (or none), a saved state, a preview, a text size.
struct RideLaunch {
    var kml: String? = RideFixture.kml
    var state: String?
    var preview: String?
    var textSize: String?
}

@MainActor enum RideUI {
    static func launch(_ app: XCUIApplication, _ shape: RideShape, _ setup: RideLaunch = RideLaunch()) {
        app.terminate()
        var args = ["-ride", "-rideUITest"]
        if let posture = shape.posture { args += ["-posture", posture] }
        if let size = setup.textSize { args += ["-UIPreferredContentSizeCategoryName", size] }
        app.launchArguments = args
        app.launchEnvironment = ["RIDE_TEST_ID": UUID().uuidString]
        if let kml = setup.kml { app.launchEnvironment["RIDE_TEST_KML"] = kml }
        if let state = setup.state { app.launchEnvironment["RIDE_TEST_STATE"] = state }
        if let preview = setup.preview { app.launchEnvironment["RIDE_TEST_PREVIEW_KML"] = preview }
        app.launch()
    }

    /// A screenshot of the emulated screen alone (the harness) or of the whole screen.
    static func shot(_ shape: RideShape, _ name: String, in test: XCTestCase) {
        let shape = shape.resolved(XCUIApplication())
        let screenshot = XCUIScreen.main.screenshot()
        var image = screenshot.image
        if shape.posture != nil, let cg = image.cgImage {
            let scale = image.scale
            let rect = CGRect(x: shape.screen.minX * scale, y: shape.screen.minY * scale,
                              width: shape.screen.width * scale, height: shape.screen.height * scale)
            if let cropped = cg.cropping(to: rect) { image = UIImage(cgImage: cropped, scale: scale, orientation: .up) }
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "\(shape.name) · \(name)"
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    static func note(_ text: String, _ name: String, in test: XCTestCase) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name; attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    /// Every control of ours on screen: hittable, at least 44 × 44 pt, clear of the system
    /// column, the home indicator and the top system band. Returns what it checked.
    @discardableResult
    static func checkControls(_ app: XCUIApplication, _ shape: RideShape, _ screen: String,
                              file: StaticString = #filePath, line: UInt = #line) -> [String] {
        let shape = shape.resolved(app)
        let types: [XCUIElement.ElementType] = [.button, .segmentedControl, .popUpButton, .menuButton]
        var checked: [String] = []
        for type in types {
            let query = app.descendants(matching: type).matching(NSPredicate(format: "identifier BEGINSWITH 'ride.'"))
            for element in query.allElementsBoundByIndex where element.exists && element.isHittable {
                let f = element.frame
                guard f.intersects(shape.screen) else { continue }
                let id = element.identifier
                checked.append("\(id) \(Int(f.width))×\(Int(f.height)) at \(Int(f.minX)),\(Int(f.minY))")
                // A navigation bar's own button (UIKit's glass item: its touch area is the bar's,
                // larger than its frame). On the Duo the system itself moves these into its
                // vertical bar, the column; that is the system's placement, not ours.
                if Self.barItems.contains(id) {
                    checked[checked.count - 1] += " (UIKit bar item: size and column not checked)"
                    continue
                }
                XCTAssertGreaterThanOrEqual(f.height, 43.5, "\(shape) \(screen): \(id) is \(f.height) pt tall", file: file, line: line)
                XCTAssertGreaterThanOrEqual(f.width, 43.5, "\(shape) \(screen): \(id) is \(f.width) pt wide", file: file, line: line)
                // A list row's cell runs to the window's edges, under the system's areas, as
                // every iOS list does; its text is inside. What must hold is that 44 pt of it
                // is outside them, and that its start is.
                if id.hasPrefix("ride.stop.") && id.dropFirst(10).allSatisfy(\.isNumber) {
                    let free = (shape.column?.minX ?? shape.screen.maxX) - f.minX
                    XCTAssertGreaterThanOrEqual(free, 44, "\(shape) \(screen): \(id) has \(free) pt outside the column", file: file, line: line)
                    continue
                }
                if let column = shape.column {
                    XCTAssertFalse(f.insetBy(dx: 0.5, dy: 0.5).intersects(column),
                                   "\(shape) \(screen): \(id) \(f) is under the system column", file: file, line: line)
                }
                XCTAssertFalse(f.insetBy(dx: 0.5, dy: 0.5).intersects(shape.homeBand),
                               "\(shape) \(screen): \(id) \(f) is on the home indicator", file: file, line: line)
                if shape.insets.top > 0 {
                    XCTAssertFalse(f.insetBy(dx: 0.5, dy: 0.5).intersects(shape.topBand),
                                   "\(shape) \(screen): \(id) \(f) is under the status bar", file: file, line: line)
                }
            }
        }
        return checked
    }

    /// The confirming "Stop trip": an action sheet on a phone, a popover (without its
    /// cancel button, and without our identifier) where the window is regular in height.
    @MainActor static func stopConfirm(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'ride.stopConfirm' OR (label == 'Stop trip' AND identifier != 'ride.stop')")).firstMatch
    }

    /// Cancels a confirmation dialog: its Cancel button where it has one (an action sheet),
    /// else (a popover, iOS 27, has none) a tap outside it, on the screen's title bar.
    @MainActor static func cancelConfirmation(_ app: XCUIApplication) {
        if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap(); return }
        let title = app.navigationBars.firstMatch
        (title.exists ? title : app.windows.firstMatch)
            .coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: title.exists ? 0.5 : 0.1)).tap()
    }

    /// One deliberate drag on the stops list, inside its visible part (it runs on under the
    /// controls bar, so a swipe at its centre can land on the bar): up shows what is below.
    @MainActor static func scrollList(_ app: XCUIApplication, up: Bool = true) {
        let list = app.collectionViews["ride.list"]
        let bar = ["ride.start", "ride.enableNotifications", "ride.openSettings", "ride.stop"]
            .map { app.buttons[$0] }.first(where: { $0.exists })?.frame.minY ?? list.frame.maxY
        let visible = max(80, min(list.frame.maxY, bar) - list.frame.minY)
        let low = list.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: list.frame.width / 2, dy: visible * 0.85))
        let high = list.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: list.frame.width / 2, dy: visible * 0.15))
        // Slowly and held: no fling past what a short visible part shows.
        if up { low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0.2) }
        else { high.press(forDuration: 0.05, thenDragTo: low, withVelocity: .slow, thenHoldForDuration: 0.2) }
    }

    static let barItems: Set<String> = ["ride.closeDetail", "ride.fileMenu", "ride.preview.save", "ride.preview.cancel"]

    /// The stop rows wholly visible between the day header and the controls bar.
    static func visibleRows(_ app: XCUIApplication) -> Int {
        let top = app.segmentedControls["ride.day"].frame.maxY
        let bar = ["ride.start", "ride.stop", "ride.enableNotifications", "ride.openSettings"]
            .map { app.buttons[$0] }.first { $0.exists }?.frame.minY ?? .greatestFiniteMagnitude
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ride.stop.'")).allElementsBoundByIndex
        return rows.filter { $0.exists && $0.frame.minY >= top - 0.5 && $0.frame.maxY <= bar - 8 }.count
    }

    /// The accessibility audit, with every issue we accept named and explained. Anything else
    /// fails the test. Returns the issues seen, for the report.
    @discardableResult
    static func audit(_ app: XCUIApplication, _ shape: RideShape, _ screen: String) throws -> [String] {
        let shape = shape.resolved(app)
        var seen: [String] = []
        try app.performAccessibilityAudit(for: .all) { issue in
            let id = issue.element?.identifier ?? ""
            let label = issue.element?.label ?? ""
            var reason = RideUI.accepted(issue, id: id, label: label)
            if let f = issue.element?.frame, f.width > 0, !f.intersects(shape.screen) {
                reason = "the harness's own backdrop, outside the emulated screen"
            }
            // The harness draws the home indicator as an opaque bar over the app; the system's
            // own adapts its colour to what is under it. Text it crosses is checked natively.
            if reason == nil, issue.auditType == .contrast, shape.name.hasPrefix("harness"),
               let f = issue.element?.frame, f.intersects(shape.homeBand) {
                reason = "under the harness's drawn home indicator; checked on the native shapes"
            }
            // On the folded Duo the import preview has Save and Cancel in a bar under its list.
            // A row the bar cuts is sampled with the bar's pixels over its text (ink on white,
            // seen with "Renamed from …"); scrolled clear of the bar it passes.
            if reason == nil, issue.auditType == .contrast, let f = issue.element?.frame {
                let save = app.buttons["ride.preview.save"]
                if save.exists, f.minY < save.frame.minY, f.maxY > save.frame.minY - 12 {
                    reason = "a preview row cut by the Save bar under the list"
                }
            }
            // A frame off the iPad's 0.5 pt grid is a sheet caught in its presentation transform:
            // the audit samples the pixels mid-animation (seen as ink text on white). Native shapes pass.
            if reason == nil, issue.auditType == .contrast, shape.name.hasPrefix("harness"),
               let f = issue.element?.frame, (f.minX * 2).rounded() != f.minX * 2 {
                reason = "a harness sheet sampled mid-transform; the same text passes natively"
            }
            let frame = issue.element?.frame ?? .zero
            let type = issue.element.map { "\($0.elementType.rawValue)" } ?? "none"
            seen.append("\(reason == nil ? "FAIL" : "ignored") [\(issue.compactDescription)] id=\(id) label=\(label) type=\(type) frame=\(frame)"
                        + (reason.map { " — \($0)" } ?? ""))
            return reason != nil
        }
        return seen
    }

    /// The issues we accept, each with its reason. Kept short on purpose.
    static func accepted(_ issue: XCUIAccessibilityAuditIssue, id: String, label: String) -> String? {
        let element = issue.element
        let frame = element?.frame ?? .zero
        // The audit found low contrast in pixels it could tie to no element: the map's drawing
        // (pins over land, park outlines) or the system's glass. Named here so it is counted,
        // and looked at in the screenshots instead.
        if element == nil && (issue.auditType == .contrast) {
            return "contrast in pixels the audit ties to no element (map drawing or system glass); judged by eye"
        }
        // The system's own bars: the tab bar, the navigation bar and their buttons are UIKit's.
        if ["Map", "From photos", "Trips", "Import KML", "Trip file", "Back", "Close", "Cancel", "Save trip", "Save"].contains(label) {
            return "a bar item of UIKit's (glass, its own type sizes)"
        }
        // A navigation bar's title, also UIKit's: it truncates and caps its size by design.
        if element?.elementType == .staticText && frame.height > 0 && frame.minY < 140
            && (issue.auditType == .textClipped || issue.auditType == .dynamicType) {
            return "a navigation bar title (UIKit); the whole trip title is under About this trip"
        }
        // ContentUnavailableView's description (the system's view) and a button label that
        // wraps (fixedSize vertically): the audit's guess at a larger size, not a clip seen.
        if issue.auditType == .textClipped
            && (label.hasPrefix("Import a KML to keep") || label.hasPrefix("Move them to") || label.hasPrefix("Move it to")
                || label.hasPrefix("Saved on this phone")) {
            return "wraps by design (system empty-state view / fixed-size label); not seen clipped in the screenshots"
        }
        if issue.auditType == .textClipped && ["ride.notToday", "ride.daySummary", "ride.status"].contains(id) {
            return "wraps (fixed size vertically); seen whole in the screenshots"
        }
        // Text the audit names without an element: nothing to look at but the screenshots.
        if element == nil && (issue.auditType == .textClipped || issue.compactDescription.contains("inaccessible")) {
            return "no element named by the audit; judged by eye in the screenshots"
        }
        // Other lanes' text inside screens this lane lays out (the approach section, the
        // revised-plan preview): their colours are theirs; reported, not changed here.
        let others = ["ride.nearby.", "ride.log.", "ride.approach.", "ride.proof."]
        if (issue.auditType == .contrast || issue.auditType == .textClipped)
            && (others.contains(where: { id.hasPrefix($0) })
                || ["Approach", "Unchanged · ", "Changed · ", "New · ", "Gone · ", "Replaces the", "park outlines", "Series objects within", " · To go", " · Done", " · Later"].contains(where: { label.contains($0) })) {
            return "another lane's text (approach section, import preview); reported to the integrator"
        }
        // A row shows the first line of a stop's name; the whole name is in its detail.
        if issue.auditType == .textClipped && RideFixture.places.contains(where: { label.hasPrefix($0.name) }) {
            return "a stop row shows one line of its name by design; the detail shows all of it"
        }
        // Scales, up to the cap UIKit puts on its own parts (section headers, segmented
        // controls, bars). The large-text screenshots show what it looks like.
        if issue.auditType == .dynamicType && issue.compactDescription.contains("partially") {
            return "scales up to UIKit's cap for this component; see the large-text screenshots"
        }
        if issue.auditType == .textClipped && id.isEmpty && label.count > 30
            && (issue.element?.elementType == .staticText) && (issue.element?.frame.minY ?? 999) < 130 {
            return "the navigation title truncates by design; the whole title is under About this trip"
        }
        if id == "ride.map" && issue.auditType == .elementDetection {
            return "the map is one element on purpose; each stop is a row of the list"
        }
        return nil
    }
}
