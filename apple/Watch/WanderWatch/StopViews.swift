import SwiftUI

/// The day's stops still to go, nearest first when a fix can place them.
struct StopListScreen: View {
    @ObservedObject var model: RadarModel

    var body: some View {
        let snap = model.snapshot
        let placed = snap.status == .radar ? snap.byDistance : []
        List {
            if let day = model.day {
                if !placed.isEmpty {
                    ForEach(placed) { dot in
                        row(dot.id, dot.name, "\(dot.distanceText) · \(RadarGeometry.compassWord(dot.bearing))",
                            nearest: dot.nearest, dim: snap.dimmed)
                    }
                } else {
                    ForEach(day.pending) { stop in
                        row(stop.id, stop.name, snap.quality.note ?? "No position", nearest: false, dim: true)
                    }
                }
                if snap.setAside > 0 {
                    Text("\(snap.setAside) Done or Later, not shown")
                        .font(.footnote).foregroundStyle(WatchPalette.muted)
                        .listRowBackground(Color.clear)
                }
            } else {
                Text("No trip on the watch").foregroundStyle(WatchPalette.muted)
            }
        }
        .navigationTitle("Stops")
    }

    private func row(_ id: String, _ name: String, _ detail: String, nearest: Bool, dim: Bool) -> some View {
        Button { model.path.append(.stop(id)) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                    .foregroundStyle(nearest ? WatchPalette.parcel : WatchPalette.ink)
                    .lineLimit(2)
                Text(detail).font(.footnote.monospacedDigit())
                    .foregroundStyle(WatchPalette.muted)
            }
            .opacity(dim ? 0.7 : 1)
        }
        .accessibilityIdentifier("stops.\(id)")
    }
}

/// One stop: name, distance and direction in words, the first lines of its access notes.
struct StopDetailScreen: View {
    @ObservedObject var model: RadarModel
    let id: String

    var body: some View {
        let snap = model.snapshot
        let dot = snap.byDistance.first { $0.id == id }
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let stop = model.stop(id: id) {
                    Text(stop.name).font(.title3.weight(.semibold)).foregroundStyle(WatchPalette.parcel)
                        .fixedSize(horizontal: false, vertical: true)
                    if let dot {
                        Text(dot.distanceText).font(.system(size: 30, weight: .semibold).monospacedDigit())
                            .foregroundStyle(WatchPalette.ink.opacity(snap.dimmed ? 0.6 : 1))
                            .accessibilityIdentifier("stop.distance")
                        Text(direction(dot, snap)).font(.body).foregroundStyle(WatchPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if !snap.notes.isEmpty {
                            Text(snap.notes.joined(separator: " · ")).font(.footnote.weight(.semibold))
                                .foregroundStyle(WatchPalette.warn)
                        }
                    } else {
                        Text(snap.quality.note ?? "Not placed").font(.body).foregroundStyle(WatchPalette.warn)
                    }
                    if stop.progress != .pending {
                        Text("Set \(stop.progress.rawValue) on the phone").font(.footnote)
                            .foregroundStyle(WatchPalette.muted)
                    }
                    if !stop.notes.isEmpty {
                        Text("Access notes, as imported").font(.footnote.weight(.semibold))
                            .foregroundStyle(WatchPalette.muted).padding(.top, 4)
                        Text(stop.notes).font(.footnote).foregroundStyle(WatchPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("A planned stop. Done and Later are set on the phone.")
                        .font(.footnote).foregroundStyle(WatchPalette.muted).padding(.top, 4)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("This stop is no longer in the day").foregroundStyle(WatchPalette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Stop")
    }

    /// "North-east of you, ahead right": the compass point always, the turn only when the
    /// dial has a heading to turn by.
    private func direction(_ dot: RadarDot, _ snap: RadarSnapshot) -> String {
        let point = RadarGeometry.compassWord(dot.bearing)
        let cap = point.prefix(1).uppercased() + point.dropFirst()
        guard snap.heading.degrees != nil else { return "\(cap) of you" }
        return "\(cap) of you, \(RadarGeometry.relativeWord(dot.relative))"
    }
}
