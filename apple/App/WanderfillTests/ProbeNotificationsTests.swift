#if DEBUG
import UserNotifications
import XCTest
@testable import Wanderfill

@MainActor final class ProbeNotificationsTests: XCTestCase {
    func testRequestsAlertPermissionAndReflectsDenial() async {
        let delivery = NotificationDelivery()
        delivery.permission = .init(status: .denied, alerts: false, sound: false)
        let notifications = ProbeNotifications(delivery: delivery)
        await notifications.requestPermission()
        XCTAssertEqual(delivery.authorizationRequests, 1)
        XCTAssertFalse(notifications.enabled)
        XCTAssertTrue(notifications.needsSettings)
        await notifications.send(.armed)
        XCTAssertTrue(delivery.requests.isEmpty)
        XCTAssertNotNil(notifications.lastError)
    }

    func testEachEventSchedulesAnImmediateAudibleLocalNotification() async {
        let delivery = NotificationDelivery()
        let notifications = ProbeNotifications(delivery: delivery)
        XCTAssertTrue(delivery.delegate === notifications)
        await notifications.sendTest()
        await notifications.send(.armed)
        await notifications.send(.arrived(1))
        XCTAssertEqual(delivery.requests.map(\.content.title),
                       ["Wanderfill notification test", "Test point armed", "Test point nearby"])
        XCTAssertTrue(delivery.requests[1].content.body.contains("50 m"))
        XCTAssertTrue(delivery.requests[1].content.body.contains("20 m"))
        XCTAssertTrue(delivery.requests[2].content.body.contains("Return alert 1"))
        XCTAssertEqual(Set(delivery.requests.map(\.identifier)).count, 3)
        for request in delivery.requests {
            XCTAssertNil(request.trigger)
            XCTAssertNotNil(request.content.sound)
            XCTAssertTrue(request.content.userInfo.isEmpty)
            XCTAssertEqual(request.content.threadIdentifier, "wanderfill-nearby-probe")
        }
        XCTAssertNil(notifications.lastError)
    }

    func testRevokingPermissionBetweenEventsPreventsFurtherDelivery() async {
        let delivery = NotificationDelivery()
        let notifications = ProbeNotifications(delivery: delivery)
        await notifications.send(.armed)
        delivery.permission = .init(status: .denied, alerts: false, sound: false)
        await notifications.send(.arrived(1))
        XCTAssertEqual(delivery.requests.count, 1)
        XCTAssertFalse(notifications.enabled)
        XCTAssertNotNil(notifications.lastError)
    }

    func testAlertAndSoundSettingsAreReportedSeparately() async {
        let delivery = NotificationDelivery()
        let notifications = ProbeNotifications(delivery: delivery)
        delivery.permission = .init(status: .authorized, alerts: false, sound: true)
        await notifications.refresh()
        XCTAssertFalse(notifications.enabled)
        XCTAssertTrue(notifications.needsSettings)
        delivery.permission = .init(status: .authorized, alerts: true, sound: false)
        await notifications.refresh()
        XCTAssertTrue(notifications.enabled)
        XCTAssertTrue(notifications.status.contains("sound is off"))
    }

    func testDeliveryFailureIsVisibleAndNotRetried() async {
        let delivery = NotificationDelivery()
        delivery.failure = NSError(domain: "ProbeTest", code: 1,
                                   userInfo: [NSLocalizedDescriptionKey: "Test delivery failure"])
        let notifications = ProbeNotifications(delivery: delivery)
        await notifications.send(.arrived(1))
        XCTAssertEqual(delivery.requests.count, 1)
        XCTAssertEqual(notifications.lastError, "Alert not sent: Test delivery failure")
    }
}

@MainActor private final class NotificationDelivery: ProbeNotificationDelivering {
    weak var delegate: (any UNUserNotificationCenterDelegate)?
    var permission = ProbeNotificationAccess(status: .authorized, alerts: true, sound: true)
    var authorizationRequests = 0
    var requests: [UNNotificationRequest] = []
    var failure: Error?
    func access() async -> ProbeNotificationAccess { permission }
    func requestAccess() async throws { authorizationRequests += 1 }
    func add(_ request: UNNotificationRequest) async throws {
        requests.append(request)
        if let failure { throw failure }
    }
}
#endif
