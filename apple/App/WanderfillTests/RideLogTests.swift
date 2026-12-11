import CoreLocation
import SwiftUI
import UserNotifications
import XCTest
@testable import Wanderfill

/// Made-up stops near -27.1, -109.4; 0.001 degree of latitude is about 111 m.
private let stopA = RideLogStop(id: "a", order: 1, name: "First", day: "2026-12-10",
                                places: [CLLocation(latitude: -27.1, longitude: -109.4)], progress: .pending)
private let stopB = RideLogStop(id: "b", order: 2, name: "Second", day: "2026-12-10",
                                places: [CLLocation(latitude: -27.11, longitude: -109.4)], progress: .pending)
private let stopC = RideLogStop(id: "c", order: 3, name: "Third \"quoted\"", day: "2026-12-11",
                                places: [CLLocation(latitude: -27.12, longitude: -109.4)], progress: .pending)

@MainActor private final class FakeDevice: RideLogDevice {
    var batteryMonitoring = false
    var batteryLevel: Int? = 80
    var batteryState = "unplugged"
    var lowPower = false
    var inBackground = false
}

@MainActor final class RideLogTests: XCTestCase {
    private var directory: URL!
    private var clock = Date(timeIntervalSince1970: 1_797_000_000)
    private var stops = [stopA, stopB, stopC]
    private let device = FakeDevice()

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ride-log-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func makeLog(rotateBytes: Int = RideLog.rotateAt) -> RideLog {
        RideLog(directory: directory, device: device, now: { [unowned self] in clock }, rotateBytes: rotateBytes,
                observeApp: false) { [unowned self] in
            RideLogContext(stops: stops, notificationsEnabled: true, radius: 100)
        }
    }
    private func at(_ seconds: TimeInterval) -> Date { clock.addingTimeInterval(seconds) }
    private func location(_ lat: Double, accuracy: Double = 5, time: Date) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: -109.4), altitude: 0,
                   horizontalAccuracy: accuracy, verticalAccuracy: 5, course: -1, speed: 1.4, timestamp: time)
    }
    private func fix(_ log: RideLog, _ lat: Double, at seconds: TimeInterval) {
        log.record(.fixAccepted(location(lat, time: at(seconds))), at: at(seconds))
    }
    private func reject(_ log: RideLog, _ lat: Double, accuracy: Double, at seconds: TimeInterval) {
        log.record(.fixRejected(accuracy: accuracy, age: 0,
                                coordinate: CLLocationCoordinate2D(latitude: lat, longitude: -109.4)), at: at(seconds))
    }
    private func lines(_ url: URL? = nil) throws -> [[String: Any]] {
        let text = try String(contentsOf: url ?? directory.appendingPathComponent(RideLog.fileName), encoding: .utf8)
        return try text.split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }
    private func events(_ name: String) throws -> [[String: Any]] { try lines().filter { $0["e"] as? String == name } }

    // MARK: the file

    func testEveryEventWritesItsSchemaWithTimeAndNameFirst() throws {
        let log = makeLog()
        log.record(.imported(places: 3, stops: 3), at: at(0))
        log.record(.dayAssigned(stop: "c", day: "2026-12-11"), at: at(1))
        log.record(.sessionStarted(day: "2026-12-10", radius: 100, pending: 2), at: at(2))
        fix(log, -27.102, at: 3)
        reject(log, -27.1, accuracy: 45, at: 4)
        fix(log, -27.1005, at: 5)
        log.record(.gpsFailed("denied"), at: at(6))
        log.record(.alertSent(stops: ["a"], distances: [55.56], accuracy: 5), at: at(7))
        log.record(.alertFailed(stops: ["b"]), at: at(8))
        log.record(.progressChanged(stop: "a", to: .done, distance: 50, accuracy: 5), at: at(9))
        log.appMoved(toBackground: true)
        stops = [RideLogStop(id: "a", order: 1, name: "First", day: "2026-12-10", places: stopA.places, progress: .done),
                 stopB, stopC]
        log.record(.sessionStopped(reason: "stop"), at: at(10))

        let raw = try String(contentsOf: log.fileURL, encoding: .utf8).split(separator: "\n")
        let stamp = try NSRegularExpression(pattern: #"^\{"t":"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(Z|[+-]\d\d:\d\d)","e":""#)
        for line in raw {
            XCTAssertEqual(stamp.numberOfMatches(in: String(line), range: NSRange(line.startIndex..., in: line)), 1, String(line))
        }
        let all = try lines()
        XCTAssertEqual(all.map { $0["e"] as? String }, [
            "logOpened", "imported", "dayAssigned", "sessionStarted", "plan", "battery", "fix", "rejectStart",
            "rejectEnd", "fix", "gpsFailed", "alert", "alertFailed", "progress", "approach", "app", "approach",
            "battery", "sessionStopped",
        ])
        XCTAssertEqual(all[0]["v"] as? Int, 1)
        XCTAssertNotNil(all[0]["os"])
        XCTAssertEqual(all[1]["places"] as? Int, 3)
        XCTAssertEqual(all[2]["name"] as? String, "Third \"quoted\"")
        XCTAssertEqual(all[2]["day"] as? String, "2026-12-11")
        XCTAssertEqual(all[3]["radius"] as? Int, 100)
        XCTAssertEqual(all[3]["pending"] as? Int, 2)
        XCTAssertEqual(all[3]["notifications"] as? Bool, true)
        XCTAssertEqual(all[3]["app"] as? String, "foreground")
        let plan = try XCTUnwrap(all[4]["stops"] as? [[String: Any]])
        XCTAssertEqual(plan.map { $0["id"] as? String }, ["a", "b", "c"])
        XCTAssertEqual(plan[0]["lat"] as? Double, -27.1)
        XCTAssertEqual(plan[2]["state"] as? String, "pending")
        XCTAssertEqual(all[5]["why"] as? String, "start")
        XCTAssertEqual(all[5]["level"] as? Int, 80)
        XCTAssertEqual(all[5]["state"] as? String, "unplugged")
        XCTAssertEqual(all[5]["lowPower"] as? Bool, false)
        XCTAssertEqual(all[6]["why"] as? String, "first")
        XCTAssertEqual(all[6]["since"] as? Int, 1)
        XCTAssertEqual(all[6]["lat"] as? Double, -27.102)
        XCTAssertEqual(all[6]["acc"] as? Int, 5)
        XCTAssertEqual(all[6]["spd"] as? Double, 1.4)
        XCTAssertEqual(all[7]["acc"] as? Int, 45)
        XCTAssertEqual(all[8]["n"] as? Int, 1)
        XCTAssertEqual(all[8]["ended"] as? String, "fix")
        XCTAssertEqual(all[9]["why"] as? String, "moved")
        XCTAssertEqual(all[10]["error"] as? String, "denied")
        XCTAssertEqual(all[11]["stops"] as? [String], ["a"])
        XCTAssertEqual(all[11]["names"] as? [String], ["First"])
        XCTAssertEqual(all[11]["dist"] as? [Double], [55.6])
        XCTAssertEqual(all[12]["stops"] as? [String], ["b"])
        XCTAssertEqual(all[13]["to"] as? String, "done")
        XCTAssertEqual(all[13]["dist"] as? Int, 50)
        XCTAssertEqual(all[13]["running"] as? Bool, true)
        XCTAssertEqual(all[13]["n"] as? Int, 1)
        XCTAssertEqual(all[14]["why"] as? String, "progress")
        XCTAssertEqual(all[15]["state"] as? String, "background")
        // At Stop, only the active day's stops still to go: b (a is Done here, c is tomorrow's).
        XCTAssertEqual(all[16]["stop"] as? String, "b")
        XCTAssertEqual(all[16]["why"] as? String, "stop")
        XCTAssertEqual(all[17]["why"] as? String, "stop")
        XCTAssertEqual(all[18]["reason"] as? String, "stop")
        XCTAssertEqual(all[18]["rejected"] as? Int, 1)
        XCTAssertEqual(all[18]["lastFix"] as? Int, 5)
    }

    func testALineIsOnDiskWhenRecordReturnsAndAReopenAppends() throws {
        let log = makeLog()
        log.record(.imported(places: 1, stops: 1), at: at(0))
        // Read with a separate reader while the writer is still open.
        XCTAssertEqual(try lines().last?["e"] as? String, "imported")
        let again = makeLog()
        again.record(.imported(places: 2, stops: 2), at: at(1))
        XCTAssertEqual(try lines().compactMap { $0["e"] as? String },
                       ["logOpened", "imported", "logOpened", "imported"])
        _ = log
    }

    func testATornLastLineIsClosedOnOpeningAndSkippedByTheSummary() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(RideLog.fileName)
        let torn = #"{"t":"2026-12-10T09:00:00.000+00:00","e":"sessionStarted","day":"2026-12-10","radius":100}"#
            + "\n" + #"{"t":"2026-12-10T09:00:0"#
        try Data(torn.utf8).write(to: url)
        let log = makeLog()
        log.record(.imported(places: 1, stops: 1), at: at(0))
        let text = try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertEqual(text[1], #"{"t":"2026-12-10T09:00:0"#)
        XCTAssertTrue(text[2].contains("logOpened"))
        let summary = RideLogSummary.make(lines: RideLog.lines(in: [url]), radius: 100)
        XCTAssertEqual(summary.unreadable, 1)
        XCTAssertEqual(summary.sessions.count, 1)
    }

    func testARotationInTheMiddleOfATripContinuesItEvenInTheNewerFileAlone() throws {
        let log = makeLog(rotateBytes: 2_500)
        log.record(.sessionStarted(day: "2026-12-10", radius: 100, pending: 2), at: at(0))
        for index in 0..<40 { fix(log, -27.2 - Double(index) * 0.001, at: Double(index) * 20 + 1) }
        log.record(.progressChanged(stop: "b", to: .done, distance: 900, accuracy: 5), at: at(900))
        XCTAssertTrue(FileManager.default.fileExists(atPath: log.oldFileURL.path))
        let current = try lines()
        XCTAssertEqual(current.first?["rotated"] as? Bool, true)
        let continued = try XCTUnwrap(current.first { $0["e"] as? String == "sessionContinued" })
        XCTAssertEqual(continued["day"] as? String, "2026-12-10")
        XCTAssertEqual(continued["hadFix"] as? Bool, true)
        XCTAssertEqual(continued["batteryStart"] as? Int, 80)
        XCTAssertEqual(current[2]["e"] as? String, "plan")
        for files in [[log.fileURL], log.files] {
            let summary = RideLogSummary.make(lines: RideLog.lines(in: files), radius: 100)
            XCTAssertEqual(summary.sessions.count, 1)
            XCTAssertEqual(summary.sessions[0].start, at(0))
            XCTAssertEqual(summary.sessions[0].batteryStart, 80)
            let reason = try XCTUnwrap(summary.stops.first { $0.id == "b" }?.reason)
            XCTAssertTrue(reason.hasPrefix("The closest accepted fix was"), reason)
        }
    }

    func testACharacterTornInTheMiddleSpoilsOnlyItsOwnLine() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(RideLog.fileName)
        let good = #"{"t":"2026-12-10T09:00:00.000+00:00","e":"sessionStarted","day":"2026-12-10","radius":100}"#
        let cyrillic = Data(#"{"t":"2026-12-10T09:01:00.000+00:00","e":"dayAssigned","stop":"a","name":"Северный"#.utf8)
        var bytes = Data((good + "\n").utf8)
        bytes.append(cyrillic.prefix(cyrillic.count - 1))       // the last letter cut in half
        bytes.append(Data("\n".utf8))
        bytes.append(Data(#"{"t":"2026-12-10T09:02:00.000+00:00","e":"sessionStopped","reason":"stop"}"#.utf8))
        bytes.append(Data("\n".utf8))
        try bytes.write(to: url)
        XCTAssertNil(try? String(contentsOf: url, encoding: .utf8))
        let read = RideLog.lines(in: [url])
        XCTAssertEqual(read.count, 3)
        let summary = RideLogSummary.make(lines: read, radius: 100)
        XCTAssertEqual(summary.unreadable, 1)
        XCTAssertEqual(summary.sessions.count, 1)
        XCTAssertNotNil(summary.sessions[0].stop)
    }

    func testRotationKeepsOneOldFile() throws {
        let log = makeLog(rotateBytes: 1_500)
        for index in 0..<60 { log.record(.dayAssigned(stop: "a", day: "2026-12-1\(index % 2)"), at: at(Double(index))) }
        let old = directory.appendingPathComponent(RideLog.oldFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("ride-log") }
        XCTAssertEqual(Set(files), [RideLog.fileName, RideLog.oldFileName])
        let current = try lines()
        XCTAssertEqual(current.first?["e"] as? String, "logOpened")
        XCTAssertEqual(current.first?["rotated"] as? Bool, true)
        XCTAssertLessThanOrEqual(try Data(contentsOf: log.fileURL).count, 1_500)
        XCTAssertLessThanOrEqual(try Data(contentsOf: old).count, 1_500)
        // The newest line is in the current file; the lines in both files are in order.
        let both = RideLog.lines(in: log.files)
        XCTAssertTrue(both.last?.contains("2026-12-11") ?? false)
        XCTAssertEqual(log.files, [old, log.fileURL])
    }

    func testClearRemovesBothFilesButNotDuringATrip() throws {
        let log = makeLog(rotateBytes: 600)
        for index in 0..<20 { log.record(.dayAssigned(stop: "a", day: "2026-12-10"), at: at(Double(index))) }
        log.record(.sessionStarted(day: "2026-12-10", radius: 100, pending: 2), at: at(30))
        log.clear()
        XCTAssertGreaterThan(try lines().count, 1)
        log.record(.sessionStopped(reason: "stop"), at: at(31))
        log.clear()
        XCTAssertEqual(log.files, [log.fileURL])
        XCTAssertEqual(try lines().map { $0["e"] as? String }, ["logOpened"])
    }

    // MARK: sampling

    func testFixesAreSampledByTimeDistanceGapAndAlert() throws {
        let log = makeLog()
        log.record(.sessionStarted(day: "2026-12-10", radius: 100, pending: 2), at: at(0))
        fix(log, -27.2, at: 2)          // first
        fix(log, -27.2001, at: 3)       // 11 m, 1 s: not written
        fix(log, -27.2003, at: 4)       // 33 m from the written one: moved
        fix(log, -27.2003, at: 10)      // not written
        fix(log, -27.2003, at: 19)      // 15 s since the last written: interval
        fix(log, -27.2003, at: 49)      // 30 s with no fix: gap
        fix(log, -27.2004, at: 50)      // not written...
        log.record(.alertSent(stops: ["a"], distances: [11000], accuracy: 5), at: at(50.2))  // ...until it alerts
        fix(log, -27.2004, at: 51)      // not written: the alert fix was the last written
        let fixes = try events("fix")
        XCTAssertEqual(fixes.map { $0["why"] as? String }, ["first", "moved", "interval", "gap", "alert"])
        XCTAssertEqual(fixes[0]["since"] as? Int, 2)
        XCTAssertEqual(fixes[3]["gap"] as? Int, 30)
        let names = try lines().compactMap { $0["e"] as? String }
        XCTAssertEqual(names.firstIndex(of: "alert"), names.lastIndex(of: "fix")! + 1)
    }

    func testRejectedFixesAreRunsWithCountAndAccuracyRange() throws {
        let log = makeLog()
        log.record(.sessionStarted(day: "2026-12-10", radius: 100, pending: 2), at: at(0))
        fix(log, -27.2, at: 1)
        reject(log, -27.2, accuracy: 30, at: 2)
        reject(log, -27.2, accuracy: 65, at: 3)
        reject(log, -27.2, accuracy: 40, at: 4)
        fix(log, -27.2, at: 5)
        reject(log, -27.2, accuracy: -1, at: 6)
        log.record(.sessionStopped(reason: "stop"), at: at(8))
        XCTAssertEqual(try events("rejectStart").count, 2)
        let ends = try events("rejectEnd")
        XCTAssertEqual(ends.count, 2)
        XCTAssertEqual(ends[0]["n"] as? Int, 3)
        XCTAssertEqual(ends[0]["accMin"] as? Int, 30)
        XCTAssertEqual(ends[0]["accMax"] as? Int, 65)
        XCTAssertEqual(ends[0]["secs"] as? Int, 3)
        XCTAssertEqual(ends[1]["ended"] as? String, "stop")
        XCTAssertNil(ends[1]["accMin"])
        XCTAssertNil(try events("rejectStart")[1]["lat"])
        XCTAssertEqual(try events("sessionStopped").first?["rejected"] as? Int, 4)
    }

    func testClosestApproachIsWrittenOnProgressAndForPendingStopsAtStop() throws {
        let log = makeLog()
        log.record(.sessionStarted(day: "2026-12-10", radius: 100, pending: 2), at: at(0))
        fix(log, -27.1027, at: 1)                       // 300 m from a
        fix(log, -27.10117, at: 20)                     // 130 m from a
        reject(log, -27.1003, accuracy: 35, at: 21)     // claims 33 m from a
        reject(log, -27.1002, accuracy: 60, at: 22)
        fix(log, -27.1018, at: 40)                      // 200 m from a
        log.record(.progressChanged(stop: "a", to: .done, distance: 200, accuracy: 5), at: at(41))
        stops = [RideLogStop(id: "a", order: 1, name: "First", day: "2026-12-10", places: stopA.places, progress: .done),
                 stopB, stopC]
        log.record(.sessionStopped(reason: "stop"), at: at(50))
        let approaches = try events("approach")
        XCTAssertEqual(approaches.map { $0["stop"] as? String }, ["a", "b"])
        XCTAssertEqual(try XCTUnwrap(approaches[0]["closest"] as? Double), 130, accuracy: 1)
        XCTAssertEqual(approaches[0]["rejNear"] as? Int, 2)
        XCTAssertEqual(approaches[0]["rejAccMin"] as? Int, 35)
        XCTAssertEqual(approaches[0]["rejAccMax"] as? Int, 60)
        XCTAssertNotNil(approaches[0]["at"] as? String)
        XCTAssertEqual(approaches[1]["why"] as? String, "stop")
        XCTAssertEqual(try XCTUnwrap(approaches[1]["closest"] as? Double), 809, accuracy: 10)
    }

    func testBatteryAtStartEveryQuarterHourAndStopWithMonitoringOnlyInATrip() throws {
        let log = makeLog()
        XCTAssertFalse(device.batteryMonitoring)
        log.record(.sessionStarted(day: "2026-12-10", radius: 100, pending: 2), at: at(0))
        XCTAssertTrue(device.batteryMonitoring)
        device.batteryLevel = 70
        fix(log, -27.2, at: 600)
        device.batteryLevel = 61; device.lowPower = true
        fix(log, -27.2, at: 900)
        device.batteryLevel = nil
        log.record(.sessionStopped(reason: "stop"), at: at(1000))
        XCTAssertFalse(device.batteryMonitoring)
        let battery = try events("battery")
        XCTAssertEqual(battery.map { $0["why"] as? String }, ["start", "interval", "stop"])
        XCTAssertEqual(battery[1]["level"] as? Int, 61)
        XCTAssertEqual(battery[1]["lowPower"] as? Bool, true)
        XCTAssertNil(battery[2]["level"])
    }

    func testTheModelsOwnEventsReachTheLog() async throws {
        let delivery = LogTestDelivery()
        let notifications = ProbeNotifications(delivery: delivery)
        await notifications.refresh()
        let model = RideModel(directory: directory, manager: LogTestManager(), notifications: notifications)
        let log = RideLog(directory: directory, device: device, observeApp: false) { [weak model] in
            model?.logContext ?? RideLogContext()
        }
        model.events = log
        try model.prepareImport(Data("""
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Test</name>
        <Placemark><name>One</name><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
        <Placemark><name>Two</name><Point><coordinates>-109.4,-27.11,0</coordinates></Point></Placemark>
        </Document></kml>
        """.utf8))
        model.confirmImport()
        model.start()
        model.locationManager(CLLocationManager(), didUpdateLocations: [location(-27.1003, time: Date())])
        for _ in 0..<100 where delivery.count == 0 { await Task.yield() }
        for _ in 0..<10 { await Task.yield() }
        model.setProgress(.done, for: model.stops[1])
        model.stop()
        let names = try lines().compactMap { $0["e"] as? String }
        XCTAssertEqual(names.filter { $0 != "battery" }, ["logOpened", "imported", "sessionStarted", "plan", "fix", "alert",
                                                           "progress", "approach", "approach", "sessionStopped"])
        let summary = RideLogSummary.make(lines: RideLog.lines(in: log.files), radius: 100)
        XCTAssertNil(summary.stops.first { $0.order == 1 }?.reason)
        XCTAssertEqual(summary.stops.first { $0.order == 2 }?.reason,
                       "The closest accepted fix was 1.1 km from it; the alert radius was 100 m.")
    }
}

// MARK: the section, drawn in a window of the Duo's folded width and the iPhone's

@MainActor final class RideLogSectionTests: XCTestCase {
    func testTheSectionReadsAt382And402PointsWide() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ride-log-view-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(9 * 3600)
        let day = RideLog.dayKey(today)
        let stops = [
            RideLogStop(id: "a", order: 1, name: "North cove", day: day,
                        places: [CLLocation(latitude: -27.1, longitude: -109.4)], progress: .pending),
            RideLogStop(id: "b", order: 2, name: "Far crater on the long ridge path", day: day,
                        places: [CLLocation(latitude: -27.13, longitude: -109.4)], progress: .pending),
        ]
        let model = RideModel(directory: directory, manager: LogTestManager(),
                              notifications: ProbeNotifications(delivery: LogTestDelivery()))
        let log = RideLog(directory: directory, device: FakeDevice(), now: { today.addingTimeInterval(4000) },
                          observeApp: false) { RideLogContext(stops: stops, notificationsEnabled: true, radius: 100) }
        model.events = log
        func at(_ s: TimeInterval) -> Date { today.addingTimeInterval(s) }
        func fix(_ lat: Double, _ s: TimeInterval) {
            log.record(.fixAccepted(CLLocation(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: -109.4),
                                               altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                                               timestamp: at(s))), at: at(s))
        }
        log.record(.sessionStarted(day: day, radius: 100, pending: 2), at: at(0))
        fix(-27.105, 5)
        log.appMoved(toBackground: true)
        fix(-27.1007, 300)
        log.record(.alertSent(stops: ["a"], distances: [78], accuracy: 5), at: at(301))
        log.record(.progressChanged(stop: "a", to: .done, distance: 12, accuracy: 5), at: at(420))
        log.record(.progressChanged(stop: "b", to: .done, distance: 3200, accuracy: 5), at: at(480))
        log.record(.sessionStopped(reason: "stop"), at: at(3700))
        for _ in 0..<250 where log.summary?.sessions.first?.stop == nil || log.summary?.doneWithoutAlert.isEmpty ?? true { try await Task.sleep(nanoseconds: 20_000_000) }
        let summary = try XCTUnwrap(log.summary)
        XCTAssertEqual(summary.doneWithoutAlert.map(\.id), ["b"])

        for (width, name) in [(382.0, "Trip log section at 382 pt (Duo folded)"), (402.0, "Trip log section at 402 pt (iPhone 18 Pro)")] {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 644); window.windowLevel = .alert + 1
            let host = UIHostingController(rootView: List { RideLogSection(model: model) }.listStyle(.plain))
            window.rootViewController = host; window.makeKeyAndVisible()
            for _ in 0..<20 { try await Task.sleep(nanoseconds: 50_000_000) }
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
            window.isHidden = true
        }
    }
}

// MARK: the summary, from made-up logs

final class RideLogSummaryTests: XCTestCase {
    private func line(_ time: String, _ event: String, _ fields: String = "") -> String {
        #"{"t":"2026-12-10T\#(time).000+02:00","e":"\#(event)""# + (fields.isEmpty ? "" : "," + fields) + "}"
    }
    private var plan: String {
        line("09:00:00", "plan", #""stops":[{"id":"a","n":1,"name":"First","day":"2026-12-10"},{"id":"b","n":2,"name":"Second","day":"2026-12-10"},{"id":"c","n":3,"name":"Third","day":"2026-12-11"}]"#)
    }
    private func start(_ time: String = "09:00:00", day: String = "2026-12-10", app: String = "foreground") -> String {
        line(time, "sessionStarted", #""day":"\#(day)","radius":100,"pending":2,"notifications":true,"app":"\#(app)""#)
    }
    private func done(_ time: String, _ stop: String, day: String = "2026-12-10", running: Bool = true, dist: Int = 400) -> String {
        line(time, "progress", #""stop":"\#(stop)","day":"\#(day)","to":"done","dist":\#(dist),"acc":5,"running":\#(running)"#)
    }
    private func approach(_ time: String, _ stop: String, closest: Double?, rejected: Int = 0, why: String = "progress") -> String {
        var fields = #""stop":"\#(stop)","why":"\#(why)","rejNear":\#(rejected)"#
        if let closest { fields += #","closest":\#(closest),"at":"2026-12-10T09:30:00.000+02:00""# }
        if rejected > 0 { fields += #","rejAccMin":28,"rejAccMax":64"# }
        return line(time, "approach", fields)
    }
    private func fix(_ time: String, why: String = "first", extra: String = #""since":5"#) -> String {
        line(time, "fix", #""lat":-27.1,"lon":-109.4,"acc":5,"why":"\#(why)",\#(extra)"#)
    }
    private func reason(_ lines: [String], _ stop: String = "b") -> String? {
        RideLogSummary.make(lines: lines, radius: 100).stops.first { $0.id == stop }?.reason
    }

    func testSessionsBatteryBackgroundGapsAndAlerts() {
        let lines = [
            line("08:59:00", "logOpened", #""v":1"#),
            start(), plan,
            line("09:00:00", "battery", #""why":"start","level":92,"state":"unplugged","lowPower":false"#),
            fix("09:00:20", extra: #""since":20"#),
            line("09:10:00", "app", #""state":"background""#),
            fix("09:20:00", why: "gap", extra: #""gap":130"#),
            line("09:30:00", "alert", #""stops":["a"],"names":["First"],"dist":[84.2],"acc":5"#),
            line("09:31:00", "alert", #""stops":["a"],"names":["First"],"dist":[60],"acc":5"#),
            line("09:40:00", "rejectEnd", #""n":12,"accMin":25,"accMax":80,"secs":40,"ended":"fix""#),
            line("09:50:00", "app", #""state":"foreground""#),
            line("09:55:00", "gpsFailed", #""error":"x""#),
            line("10:00:00", "battery", #""why":"stop","level":81,"state":"unplugged","lowPower":false"#),
            line("10:00:00", "sessionStopped", #""reason":"stop","lastFix":3,"rejected":12"#),
            start("11:00:00", app: "background"),
            line("11:30:00", "battery", #""why":"interval","level":70"#),
            line("12:00:00", "fix", #""why":"interval""#),
        ]
        let summary = RideLogSummary.make(lines: lines, radius: 100)
        XCTAssertEqual(summary.sessions.count, 2)
        XCTAssertEqual(summary.sessions[0].duration, 3600)
        XCTAssertEqual(summary.sessions[0].batteryStart, 92)
        XCTAssertEqual(summary.sessions[0].batteryEnd, 81)
        XCTAssertEqual(summary.sessions[0].stopReason, "stop")
        XCTAssertNotNil(summary.sessions[0].stop)
        XCTAssertNil(summary.sessions[1].stop)          // the log ends without a Stop
        XCTAssertEqual(summary.sessions[1].duration, 3600)
        XCTAssertEqual(summary.sessions[1].batteryEnd, 70)
        XCTAssertEqual(summary.longestGap, 130)
        XCTAssertEqual(summary.rejected, 12)
        XCTAssertEqual(summary.gpsErrors, 1)
        XCTAssertEqual(summary.alerts, 2)
        XCTAssertEqual(summary.repeated.map(\.id), ["a"])
        // 40 min of the first hour and all of the second in the background.
        XCTAssertEqual(try XCTUnwrap(summary.backgroundShare), 100.0 / 120.0, accuracy: 0.001)
        XCTAssertEqual(summary.stops.first?.alerts.first?.distance, 84.2)
        XCTAssertEqual(summary.stops.map(\.id), ["a", "b", "c"])
    }

    func testAStopWithAnAlertBeforeDoneHasNoReason() {
        let lines = [start(), plan, fix("09:01:00"),
                     line("09:30:00", "alert", #""stops":["a"],"dist":[80],"acc":5"#),
                     done("09:35:00", "a", dist: 10), approach("09:35:00", "a", closest: 8)]
        XCTAssertNil(reason(lines, "a"))
        let stop = RideLogSummary.make(lines: lines, radius: 100).stops[0]
        XCTAssertEqual(stop.lastMark?.distance, 10)
        XCTAssertEqual(stop.closest, 8)
    }

    func testNoTripRunning() {
        XCTAssertEqual(reason([plan, done("09:35:00", "b", running: false)]),
                       "No trip was running when it was marked Done.")
        // A trip that ran earlier and stopped does not change it.
        XCTAssertEqual(reason([start(), plan, fix("09:01:00"), line("09:20:00", "sessionStopped", #""reason":"stop""#),
                               done("09:35:00", "b", running: false)]),
                       "No trip was running when it was marked Done.")
    }

    func testOtherDay() {
        XCTAssertEqual(reason([start(), plan, fix("09:01:00"), done("09:35:00", "c", day: "2026-12-11"),
                               approach("09:35:00", "c", closest: 20)], "c"),
                       "It was planned for 2026-12-11; the trip running was for 2026-12-10.")
    }

    func testMarkedBeforeAnyFix() {
        XCTAssertEqual(reason([start(), plan, done("09:00:30", "b"), approach("09:00:30", "b", closest: nil)]),
                       "It was marked Done before the trip had an accepted fix.")
    }

    func testClosestFixOutsideTheRadius() {
        XCTAssertEqual(reason([start(), plan, fix("09:01:00"), done("09:35:00", "b"), approach("09:35:00", "b", closest: 130.4)]),
                       "The closest accepted fix was 130 m from it; the alert radius was 100 m.")
    }

    func testFixesNearItWereRejected() {
        XCTAssertEqual(reason([start(), plan, fix("09:01:00"), done("09:35:00", "b"),
                               approach("09:35:00", "b", closest: 240, rejected: 7)]),
                       "7 fixes within 100 m of it were rejected for accuracy (reported ±28–64 m); the closest accepted fix was 240 m.")
    }

    func testAnUndeliveredAlertAndTheLogDoesNotSay() {
        let failed = line("09:30:00", "alertFailed", #""stops":["b"]"#)
        XCTAssertEqual(reason([start(), plan, fix("09:01:00"), failed, done("09:35:00", "b"), approach("09:35:00", "b", closest: 40)]),
                       "An alert for it was not delivered: iOS refused it or notifications were off.")
        XCTAssertEqual(reason([start(), plan, fix("09:01:00"), done("09:35:00", "b"), approach("09:35:00", "b", closest: 40)]),
                       "The log does not say.")
        // A Done whose approach line was lost (a crash between the two lines).
        XCTAssertEqual(reason([start(), plan, fix("09:01:00"), done("09:35:00", "b")]), "The log does not say.")
    }

    func testOnlyTheLastMarkCountsAndLaterHasNoReason() {
        let later = line("09:40:00", "progress", #""stop":"b","to":"later","running":true"#)
        XCTAssertNil(reason([start(), plan, fix("09:01:00"), done("09:35:00", "b"), approach("09:35:00", "b", closest: 400), later]))
    }

    func testFollowUpsCountAsAlertsAndRepeatsAreCountedPerKind() {
        let lines = [
            start(), plan, fix("09:01:00"),
            line("09:05:00", "alert", #""stops":["a"],"names":["First"],"dist":[78],"acc":5"#),
            line("09:06:00", "followUp", #""kind":"arrival","stops":["a"],"dist":[21],"acc":5"#),
            line("09:06:30", "followUp", #""kind":"arrival","stops":["a"],"dist":[19],"acc":5"#),
            line("09:07:00", "alertAnswered", #""stop":"a","to":"done""#),
            done("09:07:00", "a", dist: 12), approach("09:07:00", "a", closest: 8),
            // b: an approach, To go, then another approach: not a repeat.
            line("09:10:00", "alert", #""stops":["b"],"dist":[90],"acc":5"#),
            line("09:11:00", "progress", #""stop":"b","to":"pending","running":true"#),
            line("09:12:00", "alert", #""stops":["b"],"dist":[95],"acc":5"#),
            // d: only a leaving alert, then Done in the list.
            line("09:20:00", "followUp", #""kind":"leaving","stops":["d"],"names":["Fourth"],"dist":[260],"acc":5"#),
            done("09:30:00", "d", dist: 400), approach("09:30:00", "d", closest: 30),
        ]
        let summary = RideLogSummary.make(lines: lines, radius: 100)
        let a = summary.stops.first { $0.id == "a" }!, b = summary.stops.first { $0.id == "b" }!
        let d = summary.stops.first { $0.id == "d" }!
        XCTAssertNil(a.reason); XCTAssertNil(d.reason)
        XCTAssertEqual(a.repeats, ["arrival": 2])
        XCTAssertTrue(b.repeats.isEmpty)
        XCTAssertEqual(summary.alerts, 6)
        XCTAssertEqual(summary.alertLine, "6 alerts; repeated: stop 1 arrival ×2")
        let clock: (Date) -> String = { date in
            let formatter = DateFormatter(); formatter.dateFormat = "HH:mm"
            formatter.timeZone = TimeZone(secondsFromGMT: 7200); return formatter.string(from: date)
        }
        XCTAssertEqual(a.facts(time: clock), "Approach 09:05 at 78 m · Arrival 09:06 at 21 m · Arrival 09:06 at 19 m"
                       + " · Done 09:07 at 12 m, from the alert · closest accepted fix 8 m")
        XCTAssertEqual(d.facts(time: clock), "Leaving 09:20 at 260 m · Done 09:30 at 400 m · closest accepted fix 30 m")
    }

    func testAnAlertAnyTimeInTheLinesReadMeansNoReason() {
        // Done first, then an arrival alert later the same day: the stop had an alert.
        XCTAssertNil(reason([start(), plan, fix("09:01:00"), done("09:35:00", "b"), approach("09:35:00", "b", closest: 300),
                             line("09:40:00", "followUp", #""kind":"arrival","stops":["b"],"dist":[15],"acc":5"#)]))
    }

    func testARotatedOpenDoesNotEndTheTripAndAContinuationOpensIt() {
        let rotated = line("09:20:00", "logOpened", #""v":1,"rotated":true"#)
        XCTAssertEqual(reason([start(), plan, fix("09:01:00"), rotated, done("09:35:00", "b"), approach("09:35:00", "b", closest: 130)]),
                       "The closest accepted fix was 130 m from it; the alert radius was 100 m.")
        let continued = line("09:20:00", "sessionContinued",
                             #""day":"2026-12-10","radius":50,"started":"2026-12-10T09:00:00.000+02:00","app":"foreground","hadFix":true,"batteryStart":90"#)
        let newer = [rotated, continued, plan, done("09:35:00", "b"), approach("09:35:00", "b", closest: 130),
                     line("10:00:00", "sessionStopped", #""reason":"stop""#)]
        let summary = RideLogSummary.make(lines: newer, radius: 100)
        XCTAssertEqual(summary.sessions.count, 1)
        XCTAssertEqual(summary.sessions[0].duration, 3600)
        XCTAssertEqual(summary.sessions[0].batteryStart, 90)
        XCTAssertEqual(summary.stops.first { $0.id == "b" }?.reason,
                       "The closest accepted fix was 130 m from it; the alert radius was 50 m.")
        // With the older file too, the continuation adds nothing.
        XCTAssertEqual(RideLogSummary.make(lines: [start(), plan, fix("09:01:00")] + newer, radius: 100).sessions.count, 1)
    }

    func testDayFilterAndUnreadableLines() {
        let yesterday = #"{"t":"2026-12-09T09:00:00.000+02:00","e":"sessionStarted","day":"2026-12-09","radius":100}"#
        let summary = RideLogSummary.make(lines: [yesterday, "not json", start(), #"{"t":"2026-12-10T10:0"#],
                                          radius: 100, day: "2026-12-10")
        XCTAssertEqual(summary.sessions.count, 1)
        XCTAssertEqual(summary.unreadable, 2)
    }

    func testNoReasonEverCallsAPlaceVisited() {
        let reasons = [
            reason([plan, done("09:35:00", "b", running: false)]),
            reason([start(), plan, fix("09:01:00"), done("09:35:00", "b"), approach("09:35:00", "b", closest: 130)]),
            reason([start(), plan, fix("09:01:00"), done("09:35:00", "b"), approach("09:35:00", "b", closest: 40)]),
        ].compactMap { $0 }
        XCTAssertEqual(reasons.count, 3)
        for text in reasons { XCTAssertFalse(text.lowercased().contains("visit"), text) }
    }
}

@MainActor private final class LogTestDelivery: ProbeNotificationDelivering {
    var delegate: (any UNUserNotificationCenterDelegate)?
    private(set) var count = 0
    func access() async -> ProbeNotificationAccess { .init(status: .authorized, alerts: true, sound: true) }
    func requestAccess() async throws {}
    func add(_ request: UNNotificationRequest) async throws { count += 1 }
}

private final class LogTestManager: ProbeLocationManaging {
    var delegate: (any CLLocationManagerDelegate)?
    var desiredAccuracy: CLLocationAccuracy = 0
    var allowsBackgroundLocationUpdates = false
    var showsBackgroundLocationIndicator = false
    var pausesLocationUpdatesAutomatically = true
    var activityType: CLActivityType = .other
    var authorizationStatus: CLAuthorizationStatus = .authorizedWhenInUse
    func requestWhenInUseAuthorization() {}
    func startUpdatingLocation() {}
    func stopUpdatingLocation() {}
}
