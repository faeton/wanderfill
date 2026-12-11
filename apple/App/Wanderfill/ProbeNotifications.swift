#if DEBUG
import Combine
import UserNotifications

struct ProbeNotificationAccess {
    let status: UNAuthorizationStatus
    let alerts: Bool
    let sound: Bool
    /// Whether iOS lets the app's time-sensitive notifications through a Focus.
    var timeSensitive: UNNotificationSetting = .notSupported
    var enabled: Bool { status == .authorized && alerts }
}

@MainActor protocol ProbeNotificationDelivering: AnyObject {
    var delegate: (any UNUserNotificationCenterDelegate)? { get set }
    func access() async -> ProbeNotificationAccess
    func requestAccess() async throws
    func add(_ request: UNNotificationRequest) async throws
    func setCategories(_ categories: Set<UNNotificationCategory>)
}

extension ProbeNotificationDelivering {
    func setCategories(_ categories: Set<UNNotificationCategory>) {}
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
                                       sound: settings.soundSetting == .enabled,
                                       timeSensitive: settings.timeSensitiveSetting)
    }
    func requestAccess() async throws {
        _ = try await center.requestAuthorization(options: [.alert, .sound])
    }
    func add(_ request: UNNotificationRequest) async throws { try await center.add(request) }
    func setCategories(_ categories: Set<UNNotificationCategory>) { center.setNotificationCategories(categories) }
}

/// Local notifications only; no server, coordinates or account data enter a request.
@MainActor final class ProbeNotifications: NSObject, ObservableObject,
                                          UNUserNotificationCenterDelegate {
    @Published private(set) var enabled = false
    @Published private(set) var needsSettings = false
    @Published private(set) var status = "Checking notifications…"
    @Published private(set) var lastError: String?
    @Published private(set) var timeSensitive = UNNotificationSetting.notSupported
    /// Another feature's notifications (the trip's): how one shows in front, by identifier
    /// (nil: not theirs), and the owner's answer to one (identifier, action, string userInfo).
    var presenter: ((String) -> UNNotificationPresentationOptions?)?
    var responder: ((String, String, [String: String]) -> Void)?
    private let delivery: any ProbeNotificationDelivering

    init(delivery: (any ProbeNotificationDelivering)? = nil) {
        self.delivery = delivery ?? SystemProbeNotifications()
        super.init()
        self.delivery.delegate = self
    }

    func refresh() async {
        let access = await delivery.access()
        enabled = access.enabled
        timeSensitive = access.timeSensitive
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
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "wanderfill-nearby-probe"
        return await add(UNNotificationRequest(identifier: "nearby-probe-\(UUID().uuidString)",
                                               content: content, trigger: nil))
    }

    func setCategories(_ categories: Set<UNNotificationCategory>) { delivery.setCategories(categories) }

    /// Hands a request to iOS when notifications are on; false, with `lastError`, otherwise.
    @discardableResult func add(_ request: UNNotificationRequest) async -> Bool {
        await refresh()
        guard enabled else {
            lastError = "Alert not sent: notifications are disabled."
            return false
        }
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
        let identifier = notification.request.identifier
        if identifier.hasPrefix("nearby-probe-") { return [.banner, .list, .sound] }
        return await present(identifier) ?? []
    }
    private func present(_ identifier: String) -> UNNotificationPresentationOptions? { presenter?(identifier) }

    // Not the async form: UIKit asserts that the completion is called on the main thread,
    // and the async form's thunk calls it from wherever the task ended (a crash, seen on
    // the iOS 27.2 simulator when a banner's action was tapped).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request
        let identifier = request.identifier, action = response.actionIdentifier
        var info: [String: String] = [:]
        for (key, value) in request.content.userInfo {
            if let key = key as? String, let value = value as? String { info[key] = value }
        }
        nonisolated(unsafe) let finish = completionHandler
        Task { @MainActor in
            self.respond(identifier, action, info)
            finish()
        }
    }
    private func respond(_ identifier: String, _ action: String, _ info: [String: String]) {
        responder?(identifier, action, info)
    }
}
#endif
