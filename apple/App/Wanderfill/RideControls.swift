#if DEBUG
import SwiftUI

/// The bar under the trip: one primary action (Enable notifications, Start trip or Stop trip),
/// the alert distance and a test alert beside it, and the status on one line.
///
/// Start is the largest target on the screen. Stop asks once more: a tap from a pocket or a
/// glove must not end the alerts, and the trip cannot be stopped by a gesture alone.
struct RideControls: View {
    @ObservedObject var model: RideModel
    @ObservedObject private var notifications: ProbeNotifications
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    @State private var confirmingStop = false

    init(model: RideModel) {
        self.model = model; notifications = model.notifications
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if type.isAccessibilitySize {
                primary
                HStack { radius; Spacer(); testAlert }
            } else {
                HStack(spacing: 10) { primary; radius; testAlert }
            }
            RideAlertOptions(model: model)
            status
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
        .confirmationDialog("Stop this trip?", isPresented: $confirmingStop, titleVisibility: .visible) {
            Button("Stop trip", role: .destructive) { model.stop() }
                .accessibilityIdentifier("ride.stopConfirm")
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("GPS and alerts end until you start again. Done and Later stay saved.")
        }
    }

    @ViewBuilder private var primary: some View {
        if model.running {
            Button(role: .destructive) { confirmingStop = true } label: {
                Label("Stop trip", systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered).controlSize(.regular).tint(.red)
            .accessibilityIdentifier("ride.stop")
        } else if !notifications.enabled {
            if notifications.needsSettings {
                Button { openURL(URL(string: UIApplication.openSettingsURLString)!) } label: {
                    Label("Allow alerts in Settings", systemImage: "gear").frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).controlSize(.regular).tint(Brand.river)
                .accessibilityIdentifier("ride.openSettings")
            } else {
                Button { Task { await notifications.requestPermission() } } label: {
                    Label("Enable notifications", systemImage: "bell.badge").frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).controlSize(.regular).tint(Brand.river)
                .accessibilityIdentifier("ride.enableNotifications")
            }
        } else {
            Button { model.start() } label: {
                Label("Start trip", systemImage: Tab.trips.symbol).frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent).controlSize(.regular).tint(Brand.parcel)
            .disabled(!model.canStart)
            .accessibilityIdentifier("ride.start")
        }
    }

    private var radius: some View {
        Menu {
            Picker("Alert distance", selection: Binding(get: { model.saved.radius }, set: { model.setRadius($0) })) {
                ForEach(RideSavedState.radii, id: \.self) { Text("\(Int($0)) m").tag($0) }
            }
        } label: {
            Text("\(Int(model.saved.radius)) m").font(.body.monospacedDigit())
                .frame(minWidth: 56, minHeight: 44)
        }
        .disabled(model.running)
        .accessibilityLabel("Alert distance")
        .accessibilityValue("\(Int(model.saved.radius)) metres")
        .accessibilityIdentifier("ride.radius")
    }

    private var testAlert: some View {
        Button { Task { await notifications.sendTest() } } label: {
            Image(systemName: "bell").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Send test notification").disabled(!notifications.enabled)
        .accessibilityIdentifier("ride.testAlert")
    }

    private var hint: String? {
        if model.running { return nil }
        if model.selectedDay.isEmpty { return "· pick a day to start" }
        if notifications.enabled && !model.canStart { return "· nothing to go on this day" }
        return nil
    }

    /// Read at a glance: a dot that is green only while GPS is accepted, and the model's words.
    private var status: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(model.fix != nil ? Color.green : model.running ? Color.orange : Brand.unread)
                    .frame(width: 9, height: 9).accessibilityHidden(true)
                Text(model.gpsStatus).font(.footnote.weight(model.running ? .semibold : .regular))
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ride.status")
                if let hint {
                    Text(hint).font(.footnote).foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error = notifications.lastError { Text(error).font(.footnote).foregroundStyle(.red) }
        }
    }
}
#endif
