import CoreLocation
import UserNotifications
import XCTest
@testable import Wanderfill

/// The mornings after a first day, with an injected clock: the second day opens empty and
/// offers the first day's unfinished stops; the third day has no "Today" and still runs.
@MainActor final class RideDayTests: XCTestCase {
    private var directory: URL!
    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private let kml = Data("""
    <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Made-up days</name>
    <Placemark><name>A</name><description>Test (серия 68), id 201
    остановка 1 из 3</description><Point><coordinates>-109.40,-27.10,0</coordinates></Point></Placemark>
    <Placemark><name>B</name><description>Test (серия 68), id 202
    остановка 2 из 3</description><Point><coordinates>-109.39,-27.11,0</coordinates></Point></Placemark>
    <Placemark><name>C</name><description>Test (серия 68), id 203
    остановка 3 из 3</description><Point><coordinates>-109.38,-27.12,0</coordinates></Point></Placemark>
    </Document></kml>
    """.utf8)

    private func model(daysLater: Int, notifications: ProbeNotifications? = nil) -> RideModel {
        let date = Calendar.current.date(byAdding: .day, value: daysLater, to: Date())!
        let m = RideModel(directory: directory, manager: DayTestManager(), notifications: notifications, now: { date })
        m.load()
        return m
    }

    func testSecondDayOpensEmptyAndBringsOnlyUnfinishedStopsOnTap() async throws {
        let first = model(daysLater: 0)
        try first.prepareImport(kml); first.confirmImport()
        first.setProgress(.done, for: first.stops[0])
        first.setProgress(.later, for: first.stops[1])

        let next = model(daysLater: 1)
        XCTAssertEqual(next.dayTitle(next.selectedDay), "Today")
        XCTAssertEqual(next.selectedDay, next.tripDays[1])
        XCTAssertTrue(next.visibleStops.isEmpty, "nothing moved by itself")
        XCTAssertEqual(next.unfinished(notOn: next.selectedDay).map(\.order), [2, 3])

        next.moveUnfinished(to: next.selectedDay)
        XCTAssertEqual(next.visibleStops.map(\.order), [2, 3])
        XCTAssertEqual(next.day(for: next.stops[0]), next.tripDays[0], "Done stays on its day")
        XCTAssertEqual(next.progress(next.stops[1]), .pending, "Later becomes To go when brought")

        let reopened = model(daysLater: 1)
        XCTAssertEqual(reopened.visibleStops.map(\.order), [2, 3], "saved")
    }

    func testMoveIsRefusedWhileRunningAndToADayNotOfTheTrip() async throws {
        let delivery = DayTestDelivery()
        let notifications = ProbeNotifications(delivery: delivery)
        await notifications.refresh()
        let first = model(daysLater: 0, notifications: notifications)
        try first.prepareImport(kml); first.confirmImport()
        first.moveUnfinished(to: "1999-01-01")
        XCTAssertEqual(first.visibleStops.count, 3)
        first.start()
        XCTAssertTrue(first.running)
        first.moveUnfinished(to: first.tripDays[1])
        XCTAssertEqual(first.day(for: first.stops[0]), first.tripDays[0])
        first.stop()
    }

    func testThirdDayHasNoTodayAndCanStillStartTheRemainingStops() async throws {
        let first = model(daysLater: 0)
        try first.prepareImport(kml); first.confirmImport()
        first.setProgress(.done, for: first.stops[0])

        let delivery = DayTestDelivery()
        let notifications = ProbeNotifications(delivery: delivery)
        await notifications.refresh()
        let third = model(daysLater: 2, notifications: notifications)
        XCTAssertFalse(third.tripDays.contains { third.dayTitle($0) == "Today" }, "no label claims today")
        XCTAssertFalse(third.tripDays.contains { third.dayTitle($0) == "Tomorrow" })
        XCTAssertEqual(third.selectedDay, third.tripDays[0])
        XCTAssertEqual(third.visibleStops.map(\.order), [1, 2, 3])
        XCTAssertTrue(third.canStart, "the remaining stops can still be run")
        third.start()
        XCTAssertTrue(third.running)
        third.stop()
    }
}

@MainActor private final class DayTestDelivery: ProbeNotificationDelivering {
    weak var delegate: (any UNUserNotificationCenterDelegate)?
    func access() async -> ProbeNotificationAccess { .init(status: .authorized, alerts: true, sound: true) }
    func requestAccess() async throws {}
    func add(_ request: UNNotificationRequest) async throws {}
}
private final class DayTestManager: ProbeLocationManaging {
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
