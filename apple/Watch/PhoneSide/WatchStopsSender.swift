// The phone's half of the watch link: written to be added to the iPhone app's Debug trip
// feature (with ../Shared), not wired into it yet. See the watch lane's design note.
#if DEBUG
import Foundation
import WatchConnectivity

/// Where the sender hands a context: WCSession in the app, a recorder in the tests.
@MainActor protocol WatchContextChannel: AnyObject {
    /// True once the session is activated and a watch app is there to receive.
    var canSend: Bool { get }
    func send(_ context: [String: Any]) throws
}

/// Sends the trip day to the watch with `updateApplicationContext`: the latest state
/// replaces any not yet delivered, the system delivers it when the watch app next runs,
/// and a day that did not change is not sent again. Positions are never sent: only the
/// planned stops the phone already holds, and the owner's own Done / Later.
@MainActor final class WatchStopsSender {
    private let channel: any WatchContextChannel
    private var lastSent: WatchDay?
    private var waiting: WatchDay?
    private(set) var lastError: String?

    init(channel: (any WatchContextChannel)? = nil) {
        let real = channel == nil ? WCSessionChannel.shared : nil
        self.channel = channel ?? WCSessionChannel.shared
        real?.onReady = { [weak self] in self?.flush() }
    }

    /// Call whenever the plan, a stop's progress, the day or the radius changes.
    func publish(_ day: WatchDay) {
        if let lastSent, lastSent.sameContent(as: day) { waiting = nil; return }
        waiting = day
        flush()
    }

    /// Sends what is waiting, if the channel can take it now. The session calls this
    /// again when it activates or a watch app is installed.
    func flush() {
        guard let day = waiting, channel.canSend else { return }
        do {
            try channel.send(try day.context())
            lastSent = day; waiting = nil; lastError = nil
        } catch {
            // Kept waiting: the next publish or activation tries again. Nothing here is a
            // profile write, so trying again is safe.
            lastError = "\(error)"
        }
    }
}

/// The real channel: the default WCSession, activated on first use.
@MainActor final class WCSessionChannel: NSObject, WatchContextChannel, WCSessionDelegate {
    static let shared = WCSessionChannel()
    /// Told when the session becomes able to send, so a waiting day goes.
    var onReady: (() -> Void)?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var canSend: Bool {
        guard WCSession.isSupported() else { return false }
        let s = WCSession.default
        #if os(iOS)
        return s.activationState == .activated && s.isPaired && s.isWatchAppInstalled
        #else
        return s.activationState == .activated
        #endif
    }

    /// The session's state in one line, for a test host or a log.
    func describe() -> String {
        guard WCSession.isSupported() else { return "WatchConnectivity not supported" }
        let s = WCSession.default
        #if os(iOS)
        return "activation \(s.activationState.rawValue) paired \(s.isPaired) installed \(s.isWatchAppInstalled)"
            + " reachable \(s.isReachable)"
        #else
        return "activation \(s.activationState.rawValue) reachable \(s.isReachable)"
        #endif
    }

    func send(_ context: [String: Any]) throws {
        try WCSession.default.updateApplicationContext(context)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: (any Error)?) {
        Task { @MainActor in self.onReady?() }
    }

    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.onReady?() }
    }
    #endif
}
#endif
