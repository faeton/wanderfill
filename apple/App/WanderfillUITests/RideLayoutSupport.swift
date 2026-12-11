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
        let frame = XCUIApplication(bundleIdentifier: "com.apple.springboard").windows.firstMatch.frame
        if abs(frame.width - 466) < 1 {
            return RideShape(posture: nil, screen: frame, insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                             name: "native-duoFolded")
        }
        return RideShape(posture: nil, screen: frame, insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
                         name: frame.width < 500 ? "native-pro" : "native-\(Int(frame.width))")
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
        let types: [XCUIElement.ElementType] = [.button, .segmentedControl, .popUpButton, .menuButton]
        var checked: [String] = []
        for type in types {
            let query = app.descendants(matching: type).matching(NSPredicate(format: "identifier BEGINSWITH 'ride.'"))
            for element in query.allElementsBoundByIndex where element.exists && element.isHittable {
                let f = element.frame
                guard f.intersects(shape.screen) else { continue }
                let id = element.identifier
                checked.append("\(id) \(Int(f.width))×\(Int(f.height)) at \(Int(f.minX)),\(Int(f.minY))")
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
        var seen: [String] = []
        try app.performAccessibilityAudit(for: .all) { issue in
            let id = issue.element?.identifier ?? ""
            let label = issue.element?.label ?? ""
            var reason = RideUI.accepted(issue, id: id, label: label)
            if let f = issue.element?.frame, f.width > 0, !f.intersects(shape.screen) {
                reason = "the harness's own backdrop, outside the emulated screen"
            }
            let frame = issue.element?.frame ?? .zero
            let type = issue.element?.elementType.rawValue ?? -1
            seen.append("\(reason == nil ? "FAIL" : "ignored") [\(issue.compactDescription)] id=\(id) label=\(label) type=\(type) frame=\(frame)"
                        + (reason.map { " — \($0)" } ?? ""))
            return reason != nil
        }
        return seen
    }

    /// The issues we accept, each with its reason. Kept short on purpose.
    static func accepted(_ issue: XCUIAccessibilityAuditIssue, id: String, label: String) -> String? {
        let ours = id.hasPrefix("ride.")
        // The system's own bars: the tab bar, the navigation bar and their buttons are UIKit's.
        if !ours && ["Map", "From photos", "Trips", "Import KML", "Back", "Close"].contains(label) {
            return "system bar item, drawn by UIKit"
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
