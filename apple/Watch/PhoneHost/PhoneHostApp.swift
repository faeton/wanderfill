#if DEBUG
import SwiftUI

/// A test host for the watch link only, never the Wanderfill app: an iPhone app that
/// embeds the watch prototype and sends it the invented day through the same
/// `WatchStopsSender` the phone app would use. It exists so the simulators can show the
/// stops crossing without touching apple/App.
@main struct PhoneHostApp: App {
    @StateObject private var host = PhoneHost()
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 16) {
                Text("Watch link test host").font(.headline)
                Text("Sends an invented day of stops to the watch prototype. No account, no position.")
                    .font(.footnote).multilineTextAlignment(.center)
                Button("Send invented day") { host.send() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("host.send")
                Button("Mark North platform Done and send") { host.send(doneFirst: true) }
                    .accessibilityIdentifier("host.sendDone")
                Text(host.status).font(.footnote.monospaced()).accessibilityIdentifier("host.status")
            }
            .padding()
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-sendOnLaunch") { host.send() }
                if args.contains("-sendDoneOnLaunch") { host.send(doneFirst: true) }
            }
        }
    }
}

@MainActor final class PhoneHost: ObservableObject {
    @Published var status = "Nothing sent"
    private let sender = WatchStopsSender()
    private var timer: Timer?

    func send(doneFirst: Bool = false) {
        var day = WatchFixtureDay.day(now: Date())
        if doneFirst, let i = day.stops.firstIndex(where: { $0.id == "fixture:1" }) { day.stops[i].progress = .done }
        sender.publish(day)
        report()
        // Activation is asynchronous: say what happened once it has had a moment.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.report() }
        }
    }

    private func report() {
        let channel = WCSessionChannel.shared
        status = "can send: \(channel.canSend)\n" + (sender.lastError.map { "error: \($0)" } ?? "no error")
            + "\n" + channel.describe()
    }
}
#else
import SwiftUI

/// Release has no watch link: the phone side and the shared encoding are Debug-only, as
/// they will be in the phone app. This stub only lets the Release build be checked.
@main struct PhoneHostApp: App {
    var body: some Scene { WindowGroup { Text("The watch link test host is Debug only.") } }
}
#endif
