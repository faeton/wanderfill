import CoreLocation
import UserNotifications
import XCTest
@testable import Wanderfill

private let rideFixture = Data("""
<kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Test ride</name>
<description>Imported notes</description><Folder>
<Placemark><name>A</name><description>Test (серия 68), id 101
остановка 1 из 2</description><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
<Placemark><name>B</name><description>Test (серия 26), id 102
остановка 1 из 2</description><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
<Placemark><name>Island label</name><description>остановка 2 из 2</description><styleUrl>#label</styleUrl>
<Point><coordinates>-109.3,-27.1,0</coordinates></Point></Placemark>
<Placemark><name>Route</name><description>Source route</description>
<LineString><coordinates>-109.4,-27.1 -109.3,-27.1</coordinates></LineString></Placemark>
<Placemark><name>Park</name><Polygon>
<outerBoundaryIs><LinearRing><coordinates>-110,-28 -109,-28 -109,-27 -110,-28</coordinates></LinearRing></outerBoundaryIs>
<innerBoundaryIs><LinearRing><coordinates>-109.9,-27.9 -109.8,-27.9 -109.8,-27.8 -109.9,-27.9</coordinates></LinearRing></innerBoundaryIs>
</Polygon></Placemark></Folder></Document></kml>
""".utf8)

final class RideDataTests: XCTestCase {
    func testLegacyProgressDecodesWithoutLosingDoneOrAlertHistory() throws {
        let old = Data(#"{"progress":{"stop":"Done"},"notified":["stop"],"radius":50}"#.utf8)
        let saved = try JSONDecoder().decode(RideSavedState.self, from: old)
        XCTAssertEqual(saved.progress["stop"], .done)
        XCTAssertEqual(saved.notified, ["stop"])
        XCTAssertEqual(saved.radius, 50)
        XCTAssertNil(saved.firstDay)
        XCTAssertTrue(saved.days.isEmpty)
    }
    func testImportPreservesCoordinatesNotesGroupingAndPolygonHoles() throws {
        let plan = try RidePlan.parse(rideFixture)
        XCTAssertEqual(plan.title, "Test ride")
        XCTAssertEqual(plan.notes, "Imported notes")
        XCTAssertEqual(plan.places.count, 3)
        XCTAssertEqual(plan.stops.count, 2)
        XCTAssertEqual(plan.stops[0].places.count, 2)
        XCTAssertEqual(plan.places[0].coordinate, RideCoordinate(latitude: -27.1, longitude: -109.4))
        XCTAssertEqual(plan.places[0].id, "nm:68:101")
        XCTAssertFalse(plan.stops[0].isReference)
        XCTAssertTrue(plan.stops[1].isReference)
        XCTAssertEqual(plan.routes.count, 1)
        XCTAssertEqual(plan.polygons.first?.count, 2)
        XCTAssertTrue(plan.routeNotes[0].contains("Source route"))
        XCTAssertTrue(plan.warnings.isEmpty)
    }
    func testStableIDsSurviveRenameReorderAndCoordinateCorrection() throws {
        let first = try RidePlan.parse(rideFixture)
        let changed = String(decoding: rideFixture, as: UTF8.self)
            .replacingOccurrences(of: "<name>A</name>", with: "<name>Renamed</name>")
            .replacingOccurrences(of: "остановка 1 из 2", with: "остановка 3 из 4")
            .replacingOccurrences(of: "-109.4,-27.1,0", with: "-109.41,-27.11,0")
        let second = try RidePlan.parse(Data(changed.utf8))
        XCTAssertEqual(first.places[0].id, second.places[0].id)
        XCTAssertEqual(first.stops[0].id, second.stops.first { !$0.isReference }?.id)
    }
    func testInvalidCoordinatesAndDuplicateIDsRefuseWholeImport() {
        for invalid in ["NaN,-27.1,0", "-109.4,91,0", "oops", "-181,-27.1,0"] {
            let data = String(decoding: rideFixture, as: UTF8.self).replacingOccurrences(of: "-109.4,-27.1,0", with: invalid)
            XCTAssertThrowsError(try RidePlan.parse(Data(data.utf8)))
        }
        let duplicate = String(decoding: rideFixture, as: UTF8.self)
            .replacingOccurrences(of: "серия 26), id 102", with: "серия 68), id 101")
        XCTAssertThrowsError(try RidePlan.parse(Data(duplicate.utf8)))
        XCTAssertThrowsError(try RidePlan.parse(Data("<kml>broken".utf8)))
        XCTAssertThrowsError(try RidePlan.parse(Data("<kml/>".utf8)))
    }
    func testOfflineStyleHasOnlyLocalSourcesAndPreservesGeometry() throws {
        let plan = try RidePlan.parse(rideFixture)
        let style = RideMap.style(plan, offlineMap: URL(fileURLWithPath: "/tmp/test.pmtiles"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(style.utf8)) as? [String: Any])
        let sources = try XCTUnwrap(object["sources"] as? [String: [String: Any]])
        XCTAssertEqual(sources["base"]?["url"] as? String, "pmtiles://file:///tmp/test.pmtiles")
        XCTAssertFalse(style.contains("https://"))
        XCTAssertNil(object["glyphs"])
        XCTAssertNil(object["sprite"])
    }
}

@MainActor final class RideModelTests: XCTestCase {
    private var directory: URL!
    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func makeModel() async throws -> (RideModel, RideTestManager, RideTestDelivery) {
        let delivery = RideTestDelivery()
        let notifications = ProbeNotifications(delivery: delivery)
        await notifications.refresh()
        let manager = RideTestManager()
        let model = RideModel(directory: directory, manager: manager, notifications: notifications)
        try model.prepareImport(rideFixture)
        XCTAssertNil(model.plan)
        model.confirmImport()
        return (model, manager, delivery)
    }
    private func fix(_ model: RideModel, lat: Double = -27.1, lon: Double = -109.4,
                     accuracy: Double = 5, age: Double = 0) {
        model.locationManager(CLLocationManager(), didUpdateLocations: [CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), altitude: 0,
            horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: Date().addingTimeInterval(-age))])
    }
    private func drain(_ delivery: RideTestDelivery, count: Int) async {
        for _ in 0..<100 {
            if delivery.requests.count >= count { break }
            await Task.yield()
        }
        await Task.yield()
    }
    func testImportProgressAndAlertsSurviveRelaunchWithoutRestartingGPS() async throws {
        let (model, manager, delivery) = try await makeModel()
        model.start()
        XCTAssertTrue(manager.allowsBackgroundLocationUpdates)
        fix(model)
        await drain(delivery, count: 1)
        XCTAssertEqual(delivery.requests.count, 1)
        XCTAssertEqual(model.saved.notified.count, 1)
        let first = model.stops[0]
        model.setProgress(.done, for: first)
        model.setRadius(50)
        model.stop()
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        let reopened = RideModel(directory: directory)
        reopened.load()
        XCTAssertEqual(reopened.plan?.places.count, 3)
        XCTAssertEqual(reopened.progress(first), .done)
        XCTAssertEqual(reopened.saved.radius, 50)
        XCTAssertTrue(reopened.saved.notified.contains(first.id))
        XCTAssertFalse(reopened.running)
    }
    func testLingeringJitterAndReturnDoNotRepeatUntilExplicitToGo() async throws {
        let (model, _, delivery) = try await makeModel()
        model.start(); fix(model)
        await drain(delivery, count: 1)
        for _ in 0..<5 { fix(model) }
        fix(model, lat: -27.2); fix(model)
        await drain(delivery, count: 1)
        XCTAssertEqual(delivery.requests.count, 1)
        model.setProgress(.pending, for: model.stops[0])
        fix(model); await drain(delivery, count: 2)
        XCTAssertEqual(delivery.requests.count, 2)
    }
    func testDoneLaterReferenceAndInvalidFixesNeverNotify() async throws {
        let (model, _, delivery) = try await makeModel()
        model.start()
        fix(model, accuracy: 80); fix(model, age: 30)
        model.setProgress(.later, for: model.stops[0]); fix(model)
        model.setProgress(.done, for: model.stops[0]); fix(model)
        fix(model, lon: -109.3) // whole-island reference pin
        model.stop(); fix(model)
        await drain(delivery, count: 0)
        XCTAssertTrue(delivery.requests.isEmpty)
        XCTAssertTrue(model.saved.notified.isEmpty)
    }
    func testPermissionDenialStopsAndFailedDeliveryDoesNotRecordAnAlert() async throws {
        let (model, manager, delivery) = try await makeModel()
        delivery.fail = true
        model.start(); fix(model)
        await drain(delivery, count: 1)
        XCTAssertTrue(model.saved.notified.isEmpty)
        XCTAssertNotNil(model.notifications.lastError)
        manager.authorizationStatus = .denied
        model.locationManagerDidChangeAuthorization(CLLocationManager())
        XCTAssertFalse(model.running)
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
    }
    func testMalformedReimportKeepsOriginalRideAndProgress() async throws {
        let (model, _, _) = try await makeModel()
        model.setProgress(.later, for: model.stops[0])
        XCTAssertThrowsError(try model.prepareImport(Data("broken".utf8)))
        XCTAssertEqual(model.plan?.places.count, 3)
        let reopened = RideModel(directory: directory); reopened.load()
        XCTAssertEqual(reopened.progress(reopened.stops[0]), .later)
    }
    func testOnlySelectedDayCanAlertAndAssignmentsPersist() async throws {
        let (model, _, delivery) = try await makeModel()
        // Leave another physical stop on day one so its GPS session really runs.
        let twoPhysicalStops = String(decoding: rideFixture, as: UTF8.self)
            .replacingOccurrences(of: "#label", with: "#self")
        try model.prepareImport(Data(twoPhysicalStops.utf8)); model.confirmImport()
        let first = model.stops[0], tomorrow = model.tripDays[1]
        model.assign(first, to: tomorrow)
        XCTAssertFalse(model.visibleStops.contains { $0.id == first.id })
        model.start(); fix(model)
        XCTAssertTrue(model.running)
        await drain(delivery, count: 0)
        XCTAssertTrue(delivery.requests.isEmpty)
        model.stop()
        model.selectDay(tomorrow)
        model.start(); fix(model)
        await drain(delivery, count: 1)
        XCTAssertEqual(delivery.requests.count, 1)
        model.selectDay(model.tripDays[0]) // cannot switch the active trip underneath GPS
        XCTAssertEqual(model.activeDay, tomorrow)
        XCTAssertEqual(model.selectedDay, tomorrow)
        model.stop()
        let reopened = RideModel(directory: directory); reopened.load()
        XCTAssertEqual(reopened.day(for: first), tomorrow)
    }
    func testMidnightKeepsFixedAssignmentsAndSelectsTheNewDay() async throws {
        let (model, _, _) = try await makeModel()
        let firstDay = model.tripDays[0], secondDay = model.tripDays[1]
        let stop = model.stops[0]
        model.assign(stop, to: secondDay)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: Date()))
        let reopened = RideModel(directory: directory, now: { tomorrow }); reopened.load()
        XCTAssertEqual(reopened.tripDays, [firstDay, secondDay])
        XCTAssertEqual(reopened.day(for: stop), secondDay)
        XCTAssertEqual(reopened.selectedDay, secondDay)
        XCTAssertEqual(reopened.dayTitle(secondDay), "Today")
        XCTAssertFalse(reopened.running)
    }
    func testMoveUnfinishedKeepsDoneAndMakesDeferredStopsAvailableTomorrow() async throws {
        let (model, _, _) = try await makeModel()
        let done = model.stops[0], deferred = model.stops[1]
        model.setProgress(.done, for: done)
        model.setProgress(.later, for: deferred)
        model.moveUnfinishedToSecondDay()
        XCTAssertEqual(model.day(for: done), model.tripDays[0])
        XCTAssertEqual(model.progress(done), .done)
        XCTAssertEqual(model.day(for: deferred), model.tripDays[1])
        XCTAssertEqual(model.progress(deferred), .pending)
        model.selectDay("")
        model.start()
        XCTAssertFalse(model.running)
    }
}

@MainActor private final class RideTestDelivery: ProbeNotificationDelivering {
    weak var delegate: (any UNUserNotificationCenterDelegate)?
    var requests: [UNNotificationRequest] = []
    var fail = false
    func access() async -> ProbeNotificationAccess { .init(status: .authorized, alerts: true, sound: true) }
    func requestAccess() async throws {}
    func add(_ request: UNNotificationRequest) async throws {
        requests.append(request)
        if fail { throw RideImportError("Delivery failed") }
    }
}
private final class RideTestManager: ProbeLocationManaging {
    weak var delegate: (any CLLocationManagerDelegate)?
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
