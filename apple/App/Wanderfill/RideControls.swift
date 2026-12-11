#if DEBUG
import SwiftUI

/// The bar under the trip: one primary action (Enable notifications, Start trip or Stop trip),
/// the alert distance and a test alert beside it, and the alert options row. The status is
/// beside the day's counts, at the top of the list (RideStatusLine).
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
        VStack(alignment: .leading, spacing: 2) {
            if type.isAccessibilitySize {
                // At accessibility sizes the bar keeps only the one action, so that it never
                // takes the list's place; the alert settings are a section of the list.
                primary.dynamicTypeSize(...DynamicTypeSize.accessibility2)
            } else {
                HStack(spacing: 10) { primary; RideTripSettings.Radius(model: model); RideTripSettings.TestAlert(model: model) }
                RideAlertOptions(model: model)
            }
            if let error = notifications.lastError {
                Text(error).font(.footnote).foregroundStyle(.red).lineLimit(3)
            }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, type.isAccessibilitySize ? 8 : 0)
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

}

/// The alert settings beside the primary action, or, at accessibility sizes, in the list.
enum RideTripSettings {
    struct Radius: View {
        @ObservedObject var model: RideModel
        var body: some View {
            Menu {
                Picker("Alert distance", selection: Binding(get: { model.saved.radius }, set: { model.setRadius($0) })) {
                    ForEach(RideSavedState.radii, id: \.self) { Text("\(Int($0)) m").tag($0) }
                }
            } label: {
                Text("\(Int(model.saved.radius)) m").font(.body.monospacedDigit()).lineLimit(1).fixedSize()
                    .frame(minWidth: 56, minHeight: 44)
            }
            .disabled(model.running)
            .accessibilityLabel("Alert distance")
            .accessibilityValue("\(Int(model.saved.radius)) metres")
            .accessibilityIdentifier("ride.radius")
        }
    }

    struct TestAlert: View {
        @ObservedObject var model: RideModel
        var body: some View {
            Button { Task { await model.notifications.sendTest() } } label: {
                Image(systemName: "bell").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Send test notification").disabled(!model.notifications.enabled)
            .accessibilityIdentifier("ride.testAlert")
        }
    }
}

/// Read at a glance, beside the day's counts: a dot that is green only while GPS is accepted,
/// and the model's words.
struct RideStatusLine: View {
    @ObservedObject var model: RideModel
    @ObservedObject private var notifications: ProbeNotifications

    init(model: RideModel) { self.model = model; notifications = model.notifications }

    private var hint: String? {
        if model.running { return nil }
        if model.selectedDay.isEmpty { return "pick a day to start" }
        if notifications.enabled && !model.canStart { return "nothing to go on this day" }
        return nil
    }

    var body: some View {
        if let hint {
            // On one line where there is room; in a narrow column the hint goes under the
            // status, not beside it in a third column of its own.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    status
                    Text("· " + hint).font(.footnote).foregroundStyle(Brand.muted).lineLimit(1).fixedSize()
                }
                VStack(alignment: .trailing, spacing: 2) {
                    status
                    Text(hint).font(.footnote).foregroundStyle(Brand.muted)
                        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            status
        }
    }

    private var status: some View {
        HStack(spacing: 6) {
            Circle().fill(model.fix != nil ? Color.green : model.running ? Color.orange : Brand.unread)
                .frame(width: 9, height: 9).accessibilityHidden(true)
            Text(model.gpsStatus).font(.footnote.weight(model.running ? .semibold : .regular))
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ride.status")
        }
    }
}
#endif
