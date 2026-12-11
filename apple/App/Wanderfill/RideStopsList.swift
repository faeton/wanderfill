#if DEBUG
import SwiftUI

/// The trip's summary, the day picker, the stops of the day shown and the source notes.
struct RideStopsList: View {
    @ObservedObject var model: RideModel
    let plan: RidePlan

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 7) {
                    Text(plan.title).font(.headline).lineLimit(2)
                    Text("\(plan.places.count) places · \(plan.stops.count) stops").font(.caption)
                        .accessibilityIdentifier("ride.summary")
                    Picker("Trip day", selection: Binding(get: { model.selectedDay }, set: { model.selectDay($0) })) {
                        ForEach(model.tripDays, id: \.self) { Text(model.dayTitle($0)).tag($0) }
                        Text("All").tag("")
                    }.pickerStyle(.segmented).disabled(model.running).accessibilityIdentifier("ride.day")
                    Text("\(model.visibleStops.count) stops shown · \(model.selectedDay.isEmpty ? "both days" : model.selectedDay)")
                        .font(.caption).accessibilityIdentifier("ride.daySummary")
                    Text("Sketch — not on your profile").font(.caption2).foregroundStyle(.secondary)
                }.padding(.vertical, 4)
            }
            Section("Stops in the imported order") {
                ForEach(model.visibleStops) { stop in
                    Button { model.open(stop) } label: { row(stop) }
                        .accessibilityIdentifier("ride.stop.\(stop.order)")
                }
            }
            if model.selectedDay != model.tripDays[1] {
                Section {
                    Button("Move unfinished to \(model.dayTitle(model.tripDays[1]))", systemImage: "calendar.badge.clock") {
                        model.moveUnfinishedToSecondDay()
                    }.disabled(model.running).accessibilityIdentifier("ride.moveRemaining")
                }
            }
            RideNearbySection(model: model)
            RideLogSection(model: model)
            Section("Source notes") {
                Text(plan.notes).font(.caption)
                ForEach(Array(plan.routeNotes.enumerated()), id: \.offset) { _, text in Text(text).font(.caption) }
                Text("Imported access notes have not been rechecked. The dashed line is the full supplied route for both days, with no turn-by-turn guidance.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(Array(plan.warnings.enumerated()), id: \.offset) { _, warning in Text(warning).font(.caption) }
                Text("Map © OpenStreetMap contributors · Protomaps. Route: OSRM (from KML).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.listStyle(.plain)
    }

    private func row(_ stop: RideStop) -> some View {
        HStack(alignment: .top) {
            Text("\(stop.order)").font(.headline).frame(width: 25)
            VStack(alignment: .leading, spacing: 3) {
                Text(stop.name).foregroundStyle(.primary)
                Text(stop.isReference ? "Area / event label · no alert" : model.progress(stop).rawValue)
                    .font(.caption).foregroundStyle(.secondary)
                RideProofBadge(model: model, stop: stop)
                if model.selectedDay.isEmpty { Text(model.dayTitle(model.day(for: stop))).font(.caption).foregroundStyle(.secondary) }
                if let fix = model.fix {
                    Text(stop.distance(from: fix).formatted(.number.precision(.fractionLength(0))) + " m away")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if model.saved.notified.contains(stop.id) { Image(systemName: "bell.badge").accessibilityLabel("Alert sent") }
        }
    }
}
#endif
