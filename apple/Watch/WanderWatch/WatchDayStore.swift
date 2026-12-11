import Foundation
import WatchConnectivity

/// The day's stops kept on the watch, so the radar works with the phone out of reach, and
/// the stops whose wrist alert has been given. Application Support, on the watch only.
struct WatchDayStore {
    let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    private var dayURL: URL { directory.appendingPathComponent("watch-day.json") }
    private var alertedURL: URL { directory.appendingPathComponent("watch-alerted.json") }

    func loadDay() -> WatchDay? {
        (try? Data(contentsOf: dayURL)).flatMap { try? WatchDay(json: $0) }
    }

    func loadAlerted() -> Set<String> {
        (try? Data(contentsOf: alertedURL)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }

    func save(day: WatchDay?, alerted: Set<String>) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let day, let data = try? day.json() {
            try? data.write(to: dayURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: dayURL)
        }
        if let data = try? JSONEncoder().encode(alerted.sorted()) {
            try? data.write(to: alertedURL, options: .atomic)
        }
    }
}

/// Receives the day from the phone. The phone sends it with `updateApplicationContext`:
/// only the latest state matters, and the system delivers it when the watch app next runs.
final class WatchDayReceiver: NSObject, WCSessionDelegate {
    /// Called on the main actor with each day decoded, or the reason it could not be read.
    private let deliver: @MainActor (Result<WatchDay, WatchDayError>) -> Void

    init(deliver: @escaping @MainActor (Result<WatchDay, WatchDayError>) -> Void) {
        self.deliver = deliver
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: (any Error)?) {
        // A context that arrived while the app was not running is here.
        let context = session.receivedApplicationContext
        guard !context.isEmpty else { return }
        hand(context)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        hand(context)
    }

    private nonisolated func hand(_ context: [String: Any]) {
        let result: Result<WatchDay, WatchDayError>
        do { result = .success(try WatchDay(context: context)) } catch let e as WatchDayError {
            result = .failure(e)
        } catch { result = .failure(.unreadable) }
        let deliver = self.deliver
        Task { @MainActor in deliver(result) }
    }
}
