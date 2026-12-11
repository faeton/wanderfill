#if DEBUG
import SwiftUI

/// The bar under the trip: notifications, Start and Stop, the alert distance, the status.
struct RideControls: View {
    @ObservedObject var model: RideModel
    @ObservedObject private var notifications: ProbeNotifications
    @Environment(\.openURL) private var openURL

    init(model: RideModel) {
        self.model = model; notifications = model.notifications
    }
    var body: some View {
        VStack(spacing: 6) {
            if !notifications.enabled {
                if notifications.needsSettings {
                    Button("Enable alerts in Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                } else {
                    Button("Enable notifications") { Task { await notifications.requestPermission() } }
                        .accessibilityIdentifier("ride.enableNotifications")
                }
            }
            HStack {
                if model.running {
                    Button("Stop trip", role: .destructive) { model.stop() }.accessibilityIdentifier("ride.stop")
                } else {
                    Button("Start trip", systemImage: Tab.trips.symbol) { model.start() }
                        .disabled(!model.canStart)
                        .accessibilityIdentifier("ride.start")
                }
                Spacer()
                Picker("Alert distance", selection: Binding(get: { model.saved.radius }, set: { model.setRadius($0) })) {
                    ForEach(RideSavedState.radii, id: \.self) { Text("\(Int($0)) m").tag($0) }
                }.pickerStyle(.menu).disabled(model.running)
                Button { Task { await notifications.sendTest() } } label: { Image(systemName: "bell") }
                    .accessibilityLabel("Send test notification").disabled(!notifications.enabled)
            }
            RideAlertOptions(model: model)
            Text(model.gpsStatus).font(.caption).accessibilityIdentifier("ride.status")
            if let error = notifications.lastError { Text(error).font(.caption).foregroundStyle(.red) }
            Text(model.running ? "Screen may be locked. Keep the app running; Stop ends GPS."
                 : "One alert per stop. Done and Later are muted; To go enables another alert.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
#endif
