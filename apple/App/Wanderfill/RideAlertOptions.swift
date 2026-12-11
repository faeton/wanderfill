#if DEBUG
import SwiftUI
import UserNotifications

/// How alerts are delivered, under Start and Stop in the controls bar: one row that says
/// which alerts are on and whether a Focus may hold them, and opens the options sheet.
struct RideAlertOptions: View {
    @ObservedObject var model: RideModel
    @ObservedObject private var alerts: RideAlerts
    @ObservedObject private var notifications: ProbeNotifications

    init(model: RideModel) {
        self.model = model; alerts = model.alerts; notifications = model.notifications
    }

    private var kinds: String {
        (["Approach"] + (alerts.switches.arrival ? ["arrival"] : []) + (alerts.switches.leaving ? ["leaving"] : []))
            .joined(separator: ", ")
    }

    var body: some View {
        Button { alerts.optionsShown = true } label: {
            HStack(spacing: 6) {
                Image(systemName: notifications.timeSensitive == .enabled ? "bell.badge" : "bell.slash")
                    .foregroundStyle(notifications.timeSensitive == .enabled ? Brand.river : Brand.parcel)
                Text("Alerts: \(kinds)")
                    .foregroundStyle(Brand.ink)
                if notifications.enabled && notifications.timeSensitive != .enabled {
                    Text("· a Focus may hold them").foregroundStyle(Brand.parcel)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ride.alertOptions")
        .accessibilityLabel("Alert options")
        .accessibilityValue(kinds)
        .sheet(isPresented: $alerts.optionsShown) { RideAlertOptionsSheet(model: model) }
    }
}

/// The options: the follow-up switches, what iOS allows the app, and plain advice for a
/// phone with the ringer off. Says what the phone will and will not do; changes nothing in iOS.
private struct RideAlertOptionsSheet: View {
    @ObservedObject var model: RideModel
    @ObservedObject private var alerts: RideAlerts
    @ObservedObject private var notifications: ProbeNotifications
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(AppModel.self) private var app

    init(model: RideModel) {
        self.model = model; alerts = model.alerts; notifications = model.notifications
    }

    private var radius: Double { model.saved.radius }
    private func metres(_ value: Double) -> String { "\(Int(value.rounded())) m" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Approach", value: "within \(metres(radius))")
                        .accessibilityIdentifier("ride.alert.approach")
                    Toggle(isOn: $alerts.switches.arrival) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Arrival")
                            Text("Within \(metres(RideAlertGate.arrivalDistance(radius: radius))), when Approach came from farther away.")
                                .font(.caption).foregroundStyle(Brand.muted)
                        }
                    }
                    .accessibilityIdentifier("ride.alert.arrival")
                    Toggle(isOn: $alerts.switches.leaving) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Leaving")
                            Text("Over \(metres(RideAlertGate.leavingDistance(radius: radius))) away for \(Int(RideAlertGate.leavingDwell)) s after you were within \(metres(radius)), the stop still To go.")
                                .font(.caption).foregroundStyle(Brand.muted)
                        }
                    }
                    .accessibilityIdentifier("ride.alert.leaving")
                } header: {
                    Text("Each To go stop")
                } footer: {
                    Text("Each alert comes once. Done and Later silence a stop; To go or another day starts its alerts again. Stops close together share one alert.")
                }
                Section("Through a Focus") {
                    Text(timeSensitiveText).accessibilityIdentifier("ride.alert.timeSensitive")
                    if notifications.timeSensitive != .enabled {
                        Button("Open Wanderfill's notification settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("ride.alert.settings")
                    }
                }
                Section("With the ringer off") {
                    Text("The app cannot make a sound with the ringer off. The phone still vibrates for an alert if its haptics are set to play in silent mode; that is a setting of the phone, not of the app.")
                    Text("On the lock screen or a banner, touch and hold an alert for one stop to mark it Done or Later without opening the app.")
                    Text("A paired Apple Watch taps your wrist for these alerts while the phone is locked, if it mirrors the phone's notifications.")
                    Text("Keep the trip running: Stop ends GPS, and with it every alert.")
                }
                .font(.callout)
            }
            .navigationTitle("Trip alerts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if app.chrome == .top {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Close") { alerts.optionsShown = false }.accessibilityIdentifier("ride.alert.close")
                    }
                }
            }
        }
        // Layout lane: where the system takes a side (the folded Duo), a full-height sheet
        // loses its navigation bar; Close goes in that side's empty lower part, as on the
        // stop's sheet and the Explore map's (ChromePlacement, 11.7).
        .overlay {
            if app.chrome != .top {
                CornerControl {
                    Button { alerts.optionsShown = false } label: {
                        Image(systemName: "xmark").font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(Brand.atlas, in: Circle())
                    }
                    .foregroundStyle(Brand.ink)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("ride.alert.close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Layout lane: a solid sheet, so the map's orange pins do not tint the rows through
        // the glass (seen on the folded Duo).
        .presentationBackground(Brand.sheet)
        .task { await notifications.refresh() }
        .onChange(of: phase) { _, value in if value == .active { Task { await notifications.refresh() } } }
    }

    private var timeSensitiveText: String {
        guard notifications.enabled else { return "Notifications are off for Wanderfill: no trip alert can come." }
        switch notifications.timeSensitive {
        case .enabled: return "Time-sensitive alerts are allowed: trip alerts come through a Focus and the scheduled summary."
        case .disabled: return "Time-sensitive alerts are off for Wanderfill: a Focus or the scheduled summary may hold trip alerts until later."
        default: return "This build cannot mark alerts time-sensitive: a Focus or the scheduled summary may hold them."
        }
    }
}
#endif
