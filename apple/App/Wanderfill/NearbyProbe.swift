#if DEBUG
import CoreLocation
import SwiftUI

/// An explicitly started GPS walk, with local alerts and a visible Stop control.
struct NearbyProbe: View {
    @StateObject private var probe = ProbeLocation()
    @StateObject private var notifications = ProbeNotifications()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
        VStack(spacing: 14) {
            Text("Nearby field test").font(.title)
            Text(probe.status)
                .accessibilityIdentifier("nearby.status")
            if let fix = probe.fix {
                Text("GPS ±\(Int(fix.horizontalAccuracy)) m")
                    .accessibilityIdentifier("nearby.accuracy")
                if let anchor = probe.anchor {
                    Text("\(Int(fix.distance(from: anchor))) m to test point")
                        .accessibilityIdentifier("nearby.distance")
                }
            }
            if probe.anchor != nil {
                Text("Nearby alerts: \(probe.alerts)")
                    .accessibilityIdentifier("nearby.alerts")
            }
            Text(notifications.status).font(.callout)
                .accessibilityIdentifier("nearby.notifications")
            if let error = notifications.lastError {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            if notifications.needsSettings {
                Button("Open notification settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else if !notifications.enabled {
                Button("Enable notifications") { Task { await notifications.requestPermission() } }
                    .accessibilityIdentifier("nearby.enableNotifications")
            }
            Button("Send test notification") { Task { await notifications.sendTest() } }
                .disabled(!notifications.enabled)
                .accessibilityIdentifier("nearby.testNotification")
            Button("Use my position as test point") { probe.setAnchor() }
                .disabled(probe.fix == nil || !notifications.enabled)
                .accessibilityIdentifier("nearby.setAnchor")
            if probe.isRunning {
                Button("Stop test", role: .destructive) { probe.stop() }
                    .accessibilityIdentifier("nearby.stop")
            } else {
                Button("Start GPS") { probe.start() }
            }
            Text(probe.sessionActive
                 ? "Walk 50 m away, then return within 20 m. You can lock the screen. GPS runs until you stop the test; don’t force-quit the app."
                 : "Enable notifications and set a test point before walking.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        }
        .task {
            probe.onEvent = { event in Task { await notifications.send(event) } }
            probe.start()
            await notifications.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await notifications.refresh() } }
        }
        .onDisappear { probe.stop() }
    }
}
#endif
