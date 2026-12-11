#if DEBUG
import SwiftUI

/// The working surface while walking: the day picker (pinned while the list scrolls), the
/// day's stops in the imported order, one line each of state and distance, and what to do
/// when a day is empty. What is said once (counts, the sketch rule, the alert rules, the
/// source notes, the attribution) is at the end, under "About this trip".
struct RideStopsList: View {
    @ObservedObject var model: RideModel
    let plan: RidePlan
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 0) {
            // Pinned while the list scrolls, except at accessibility sizes, where it is the
            // list's first row: there every point of height goes to the stops.
            if !type.isAccessibilitySize {
                header.padding(.horizontal, 16)
                Divider()
            }
            stops
        }
    }

    private var stops: some View {
        ScrollViewReader { scroller in
            List {
                if type.isAccessibilitySize {
                    header.listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }
                Section {
                    if !todayIsATripDay { notTodayNote }
                    if model.visibleStops.isEmpty { emptyDay }
                    ForEach(model.visibleStops) { stop in
                        Button { model.open(stop) } label: { row(stop) }
                            .accessibilityIdentifier("ride.stop.\(stop.order)")
                            .listRowBackground(stop.id == model.selectedID ? Brand.river.opacity(0.12) : nil)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .id(stop.id)
                            .onAppear { model.listAnchor = model.listAnchor ?? stop.id }
                            .modifier(TrackTopRow(model: model, stop: stop))
                    }
                    if !model.visibleStops.isEmpty { leftovers }
                }
                if type.isAccessibilitySize {
                    // At accessibility sizes the bar keeps only Start / Stop; these are here.
                    Section {
                        HStack { RideTripSettings.Radius(model: model); Spacer(); RideTripSettings.TestAlert(model: model) }
                        RideAlertOptions(model: model)
                    } header: {
                        Text("Alerts").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.muted).textCase(nil)
                    }
                }
                RideNearbySection(model: model)
                RideLogSection(model: model)
                about
            }
            .listStyle(.plain)
            .accessibilityIdentifier("ride.list")
            .contentMargins(.top, 0, for: .scrollContent)
            .onChange(of: model.selectedID) { _, id in
                if let id { withAnimation { scroller.scrollTo(id) } }
            }
            // A fold makes a new list: it opens on the selection, or where the last one was.
            .onAppear {
                // The selection only while its detail is open: once closed, the owner may
                // have scrolled on, and the list opens where they were reading.
                let open = model.detailShown ? model.selectedID : nil
                if let id = open ?? model.listAnchor ?? model.selectedID { scroller.scrollTo(id, anchor: open == nil ? .top : nil) }
            }
        }
    }

    // MARK: the header, above the list so that it stays while the list scrolls

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Trip day", selection: Binding(get: { model.selectedDay }, set: { model.selectDay($0) })) {
                ForEach(model.tripDays, id: \.self) { Text(model.dayTitle($0)).tag($0) }
                Text("All").tag("")
            }
            .pickerStyle(.segmented).controlSize(.large).disabled(model.running)
            .accessibilityIdentifier("ride.day")
            let summary = Text(daySummary).font(.footnote).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ride.daySummary")
            if type.isAccessibilitySize {
                summary
                RideStatusLine(model: model)
            } else {
                HStack(alignment: .firstTextBaseline) { summary; Spacer(minLength: 8); RideStatusLine(model: model) }
            }
        }
        .textCase(nil)
        .padding(.vertical, 6)
    }

    private var daySummary: String {
        let stops = model.visibleStops.filter { !$0.isReference }
        let done = stops.filter { model.progress($0) == .done }.count
        let toGo = stops.filter { model.progress($0) == .pending }.count
        let later = stops.count - done - toGo
        var parts = ["\(toGo) to go", "\(done) done"]
        if later > 0 { parts.append("\(later) later") }
        if model.selectedDay.isEmpty { parts.append("both days") }
        return parts.joined(separator: " · ")
    }

    // MARK: rows

    /// One line for most stops: the number, the first place's name, and on the trailing side
    /// the distance while a trip runs, or Done / Later. A second line only says what the first
    /// cannot: the stop's other places, its day in All, or that it is an area label.
    private func row(_ stop: RideStop) -> some View {
        let progress = model.progress(stop)
        let muted = stop.isReference || progress != .pending
        let others = stop.places.dropFirst().map(\.displayName)
        var second: [String] = []
        if !others.isEmpty { second.append("with " + others.joined(separator: " · ")) }
        if stop.isReference { second.append("Area label · no alert") }
        if model.selectedDay.isEmpty { second.append(model.dayTitle(model.day(for: stop))) }
        return HStack(spacing: 12) {
            Text("\(stop.order)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .fixedSize()
                .foregroundStyle(stop.isReference ? Brand.muted : .white)
                .padding(4)
                .frame(minWidth: 30, minHeight: 30)
                // Darkened so that the white number reads at 4.5:1 (the brand orange alone is 3.8:1).
                .background(Circle().fill(stop.isReference ? Color.clear : muted ? Brand.unread : Brand.parcel)
                    .overlay(Circle().fill(Color.black.opacity(stop.isReference ? 0 : muted ? 0.35 : 0.22))))
                .overlay(Circle().stroke(stop.isReference ? Brand.unread : .clear, lineWidth: 1.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(stop.places.first?.displayName ?? stop.name)
                    .font(.body).lineLimit(type.isAccessibilitySize ? 3 : 1)
                    .foregroundStyle(muted ? Brand.muted : Brand.ink)
                if !second.isEmpty {
                    Text(second.joined(separator: " · ")).font(.footnote).foregroundStyle(Brand.muted)
                        .lineLimit(type.isAccessibilitySize ? 3 : 1)
                }
                // The proof lane: one line when the stop has a photo or a note kept as proof.
                RideProofBadge(model: model, stop: stop)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if !stop.isReference && progress != .pending {
                    Text(progress.rawValue).font(.footnote.weight(.semibold)).foregroundStyle(Brand.muted)
                }
                if let fix = model.fix, progress == .pending, !stop.isReference {
                    Text(Self.distance(stop.distance(from: fix), short: true))
                        .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Brand.river)
                }
            }
            if model.saved.notified.contains(stop.id) {
                Image(systemName: "bell.badge").foregroundStyle(Brand.river).accessibilityLabel("Alert sent")
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    static func distance(_ metres: Double, short: Bool = false) -> String {
        let value = metres < 1000 ? "\(Int(metres.rounded())) m" : String(format: "%.1f km", metres / 1000)
        return short ? value : value + " away"
    }

    // MARK: days

    /// Whether today is one of the trip's two stored days (from the third day on, it is not).
    private var todayIsATripDay: Bool { model.tripDays.contains { model.dayTitle($0) == "Today" } }

    private var notTodayNote: some View {
        Label("Today is not one of this trip's two days. Pick \(model.dayTitle(model.tripDays[0])) or \(model.dayTitle(model.tripDays[1])) above to run the stops planned for it.",
              systemImage: "calendar.badge.exclamationmark")
            .font(.footnote).foregroundStyle(Brand.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("ride.notToday")
    }

    /// The day shown has nothing: say why, and offer to bring the other day's unfinished
    /// stops here. The owner's tap; nothing moves by itself.
    @ViewBuilder private var emptyDay: some View {
        let day = model.selectedDay
        let other = model.unfinished(notOn: day)
        VStack(alignment: .leading, spacing: 10) {
            Text("No stops on \(model.dayTitle(day))").font(.headline)
            if other.isEmpty {
                Text("Every stop of this trip is Done or on the other day.").font(.subheadline).foregroundStyle(Brand.muted)
            } else {
                let from = model.dayTitle(model.day(for: other[0]))
                Text("\(other.count) unfinished \(other.count == 1 ? "stop is" : "stops are") on \(from).")
                    .font(.subheadline)
                    .accessibilityIdentifier("ride.emptyDayReason")
                Button {
                    model.moveUnfinished(to: day)
                } label: {
                    Label("Move \(other.count == 1 ? "it" : "them") to \(model.dayTitle(day))", systemImage: "arrow.down.to.line")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(Brand.river)
                .disabled(model.running)
                .accessibilityIdentifier("ride.moveHere")
            }
        }
        .padding(.vertical, 8)
        // No row line under it: the system starts one at the button's label, half way across.
        .listRowSeparator(.hidden)
    }

    /// After the stops: on the first day, sending what is left to the second; on the second,
    /// bringing what the first day left.
    @ViewBuilder private var leftovers: some View {
        let day = model.selectedDay
        if day == model.tripDays[0] {
            Button("Move unfinished to \(model.dayTitle(model.tripDays[1]))", systemImage: "calendar.badge.clock") {
                model.moveUnfinishedToSecondDay()
            }
            .frame(minHeight: 44)
            .disabled(model.running).accessibilityIdentifier("ride.moveRemaining")
        } else if day == model.tripDays[1] {
            let other = model.unfinished(notOn: day)
            if !other.isEmpty {
                Button("Bring \(other.count) unfinished from \(model.dayTitle(model.tripDays[0]))", systemImage: "arrow.down.to.line") {
                    model.moveUnfinished(to: day)
                }
                .frame(minHeight: 44)
                .disabled(model.running).accessibilityIdentifier("ride.moveHere")
            }
        }
    }

    // MARK: said once

    private var about: some View {
        Section {
            Text(plan.title).font(.subheadline.weight(.semibold))
            Text("\(plan.places.count) \(plan.places.count == 1 ? "place" : "places") in \(plan.stops.count) \(plan.stops.count == 1 ? "stop" : "stops")")
                .font(.footnote).accessibilityIdentifier("ride.summary")
            Text("A sketch: nothing here is on your profile. Done, Later and To go are saved on this phone only.")
                .font(.footnote).foregroundStyle(Brand.muted)
            Text("Alerts are for the day you start; Done and Later stops stay quiet. While a trip runs the screen may be locked; Stop ends GPS.")
                .font(.footnote).foregroundStyle(Brand.muted)
            if !plan.notes.isEmpty { Text(plan.notes).font(.footnote) }
            ForEach(Array(plan.routeNotes.enumerated()), id: \.offset) { _, text in Text(text).font(.footnote) }
            Text("Imported access notes have not been rechecked. The dashed line is the full supplied route for both days, with no turn-by-turn guidance.")
                .font(.footnote).foregroundStyle(Brand.muted)
            ForEach(Array(plan.warnings.enumerated()), id: \.offset) { _, warning in Text(warning).font(.footnote) }
            Text("Map © OpenStreetMap contributors · Protomaps. Route: OSRM (from KML).")
                .font(.footnote).foregroundStyle(Brand.muted)
        } header: {
            Text("About this trip").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.muted).textCase(nil)
        }
    }
}
/// Remembers the first stop in view (by id, so the position survives a new layout).
private struct TrackTopRow: ViewModifier {
    let model: RideModel
    let stop: RideStop
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.6) { visible in
                guard let order = model.stops.first(where: { $0.id == model.listAnchor })?.order else {
                    if visible { model.listAnchor = stop.id }; return
                }
                if visible, stop.order < order || !model.visibleStops.contains(where: { $0.id == model.listAnchor }) {
                    model.listAnchor = stop.id
                } else if !visible, stop.id == model.listAnchor,
                          let next = model.visibleStops.first(where: { $0.order > stop.order }) {
                    model.listAnchor = next.id
                }
            }
        } else {
            content
        }
    }
}
#endif
