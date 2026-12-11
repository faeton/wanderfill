#if DEBUG
import Combine
import UserNotifications

struct ProbeNotificationAccess {
    let status: UNAuthorizationStatus
    let alerts: Bool
    let sound: Bool
    var enabled: Bool { status == .authorized && alerts }
}

@MainActor protocol ProbeNotificationDelivering: AnyObject {
    var delegate: (any UNUserNotificationCenterDelegate)? { get set }
    func access() async -> ProbeNotificationAccess
    func requestAccess() async throws
    func add(_ request: UNNotificationRequest) async throws
}

@MainActor private final class SystemProbeNotifications: ProbeNotificationDelivering {
    private let center = UNUserNotificationCenter.current()
    var delegate: (any UNUserNotificationCenterDelegate)? {
        get { center.delegate }
        set { center.delegate = newValue }
    }
    func access() async -> ProbeNotificationAccess {
        let settings = await center.notificationSettings()
        return ProbeNotificationAccess(status: settings.authorizationStatus,
                                       alerts: settings.alertSetting == .enabled,
                                       sound: settings.soundSetting == .enabled)
    }
    func requestAccess() async throws {
        _ = try await center.requestAuthorization(options: [.alert, .sound])
    }
    func add(_ request: UNNotificationRequest) async throws { try await center.add(request) }
}

/// Local notifications only; no server, coordinates or account data enter a request.
@MainActor final class ProbeNotifications: NSObject, ObservableObject,
                                          UNUserNotificationCenterDelegate {
    @Published private(set) var enabled = false
    @Published private(set) var needsSettings = false
    @Published private(set) var status = "Checking notifications…"
    @Published private(set) var lastError: String?
    private let delivery: any ProbeNotificationDelivering

    init(delivery: (any ProbeNotificationDelivering)? = nil) {
        self.delivery = delivery ?? SystemProbeNotifications()
        super.init()
        self.delivery.delegate = self
    }

    func refresh() async {
        let access = await delivery.access()
        enabled = access.enabled
        needsSettings = access.status == .denied || (access.status == .authorized && !access.alerts)
        status = enabled ? (access.sound ? "Notifications enabled" : "Notifications enabled; sound is off in Settings")
                         : (needsSettings ? "Notifications off — enable alerts in Settings" : "Enable notifications before starting")
    }

    func requestPermission() async {
        do {
            try await delivery.requestAccess()
            lastError = nil
        } catch {
            lastError = "Could not request notifications: \(error.localizedDescription)"
        }
        await refresh()
    }

    func send(_ event: NearbyProbeGate.Event) async {
        let message: (String, String)
        switch event {
        case .armed:
            message = ("Test point armed", "You are at least 50 m away. Return within 20 m for the nearby alert.")
        case .arrived(let count):
            message = ("Test point nearby", "You are within 20 m. Return alert \(count).")
        }
        await send(title: message.0, body: message.1)
    }

    func sendTest() async {
        await send(title: "Wanderfill notification test", body: "Notifications are working. You can now start the GPS walk.")
    }

    @discardableResult func send(title: String, body: String) async -> Bool {
        await refresh()
        guard enabled else {
            lastError = "Alert not sent: notifications are disabled."
            return false
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "wanderfill-nearby-probe"
        let request = UNNotificationRequest(identifier: "nearby-probe-\(UUID().uuidString)",
                                            content: content, trigger: nil)
        do {
            try await delivery.add(request)
            lastError = nil
            return true
        } catch {
            lastError = "Alert not sent: \(error.localizedDescription)"
            return false
        }
    }

    // Foreground alerts must be explicitly presented; background delivery is iOS's job.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        notification.request.identifier.hasPrefix("nearby-probe-") ? [.banner, .list, .sound] : []
    }
}
#endif
