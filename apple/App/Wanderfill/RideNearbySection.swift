#if DEBUG
import MapKit
import SwiftUI

/// Series objects near the route that are not stops (its own Section, or nothing).
///
/// While a trip runs: the nearest few around the fix. While stopped: those along the drawn
/// route, for the evening. Suggestions about places ahead on a sketch, never "visited":
/// nothing here alerts, ticks, marks or adds a stop.
struct RideNearbySection: View {
    @ObservedObject var model: RideModel
    @ObservedObject private var store = RideNearbyStore.shared

    /// Rows shown along the route before "Show all".
    private static let alongShown = 8

    var body: some View {
        if let plan = model.plan {
            Section {
                rows(plan)
            } header: {
                Text("Nearby, not in this trip")
            } footer: {
                footer
            }
            .onAppear { store.loadIfNeeded(); refresh(plan) }
            .onChange(of: model.fix) { _, _ in refresh(plan) }
            .onChange(of: model.running) { _, _ in refresh(plan) }
            .onChange(of: model.selectedDay) { _, _ in refresh(plan) }
            .onChange(of: model.mapRevision) { _, _ in refresh(plan) }
            .onChange(of: store.index == nil) { _, _ in refresh(plan) }
        }
    }

    private var seriesNames: [Int: String] { RideNearby.seriesNames(model.plan?.places ?? []) }

    private func refresh(_ plan: RidePlan) {
        store.update(fix: model.fix, running: model.running, plan: plan)
        store.updateRoute(plan: plan)
        store.updateReach(stops: model.visibleStops, plan: plan)
    }

    @ViewBuilder private func rows(_ plan: RidePlan) -> some View {
        switch store.catalogue {
        case .unread, .loading:
            Text("Reading the series objects on this phone…").font(.callout).foregroundStyle(Brand.muted)
        case .missing:
            Text("The series object places are not on this phone; the Map tab can download them.")
                .font(.callout).foregroundStyle(Brand.muted)
                .accessibilityIdentifier("ride.nearby.missing")
        case .ready:
            if model.running {
                if model.fix == nil {
                    Text(store.around.isEmpty ? "Waiting for an accurate GPS fix."
                         : "Waiting for an accurate GPS fix; these are from the last one.")
                        .font(.callout).foregroundStyle(Brand.muted)
                    ForEach(store.around) { row($0) }
                } else if store.around.isEmpty {
                    Text("No other series object within \(RideReach.label(RideNearby.aroundRadius)).")
                        .font(.callout).foregroundStyle(Brand.muted)
                        .accessibilityIdentifier("ride.nearby.empty")
                } else {
                    ForEach(store.around) { row($0) }
                }
            } else if plan.routes.isEmpty {
                Text("This plan has no route line. Start trip to see the objects around you.")
                    .font(.callout).foregroundStyle(Brand.muted)
            } else if store.alongRoute.isEmpty {
                Text("No other series object within \(RideReach.label(RideNearby.corridor)) of the drawn route.")
                    .font(.callout).foregroundStyle(Brand.muted)
                    .accessibilityIdentifier("ride.nearby.empty")
            } else {
                let shown = store.showAllAlong ? store.alongRoute : Array(store.alongRoute.prefix(Self.alongShown))
                ForEach(shown) { row($0) }
                if store.alongRoute.count > Self.alongShown {
                    Button(store.showAllAlong ? "Show fewer" : "Show all \(store.alongRoute.count)") {
                        store.showAllAlong.toggle()
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("ride.nearby.showAll")
                }
            }
        }
    }

    private func row(_ hit: RideNearbyHit) -> some View {
        Button { store.opened = hit } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.seriesLine(hit, seriesNames)).font(.caption).foregroundStyle(Brand.muted)
                    Text(store.texts[hit.id] ?? "Object \(hit.object.id)")
                        .font(.body).foregroundStyle(Brand.ink).lineLimit(2)
                }
                Spacer(minLength: 8)
                Text(Self.where(hit)).font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Brand.ink).multilineTextAlignment(.trailing)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("ride.nearby.\(hit.object.series).\(hit.object.id)")
    }

    @ViewBuilder private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.running
                 ? "Series objects within \(RideReach.label(RideNearby.aroundRadius)) of the last GPS fix that are not stops. Not alerts, not visits."
                 : "Series objects within \(RideReach.label(RideNearby.corridor)) of the drawn route that are not stops, in route order. Not visits.")
            if case .ready(_, let made) = store.catalogue, made != "test" {
                Text("Object places as of \(made).")
            }
            if let reach = store.reach, reach.total > 0 {
                Text(RideReach.summary(total: reach.total, reached: reach.reached)
                     + " Measured from the pins to the dashed line; roads may differ.")
                    .accessibilityIdentifier("ride.reach")
            }
        }
        .font(.caption)
        // On one view, not on the Section: a sheet on a List's section does not present.
        .sheet(item: $store.opened) { hit in
            RideNearbyObjectSheet(hit: hit, series: seriesNames[hit.object.series],
                                  text: store.texts[hit.id], fix: model.fix) { store.opened = nil }
        }
    }

    static func seriesLine(_ hit: RideNearbyHit, _ names: [Int: String]) -> String {
        names[hit.object.series].map { "\($0) · series \(hit.object.series)" } ?? "Series \(hit.object.series)"
    }

    /// "340 m NE" from the fix, "120 m off the route" along it.
    static func `where`(_ hit: RideNearbyHit) -> String {
        if let bearing = hit.bearing {
            return "\(RideApproach.distanceText(hit.distance))\n\(RideApproach.word(bearing))"
        }
        if hit.distance < 10 { return "on the\ndrawn route" }
        return "\(RideApproach.distanceText(hit.distance))\noff the route"
    }
}

/// One nearby object's facts: what the trip and the text cache know, and Open in Maps.
private struct RideNearbyObjectSheet: View {
    let hit: RideNearbyHit
    let series: String?
    let text: String?
    let fix: CLLocation?
    let close: () -> Void
    @State private var full: ObjectText?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(series.map { "\($0) · series \(hit.object.series)" } ?? "Series \(hit.object.series)")
                        .font(.caption).foregroundStyle(Brand.muted)
                    Text("Object \(hit.object.id)").font(.title2.bold()).foregroundStyle(Brand.ink)
                    if let about = full?.description ?? text {
                        Text(about).foregroundStyle(Brand.ink).textSelection(.enabled)
                    } else {
                        Text("No catalogue text on this phone for this object.").foregroundStyle(Brand.muted)
                    }
                    if let link = full?.link, let url = URL(string: link), url.scheme?.hasPrefix("http") == true {
                        Link(destination: url) { Label(url.host() ?? link, systemImage: "arrow.up.right.square") }
                    }
                }
                Section {
                    LabeledContent("Where", value: whereText)
                    Text(String(format: "%.5f, %.5f", hit.object.lat, hit.object.lon))
                        .font(.caption.monospaced()).textSelection(.enabled)
                    Button("Open in Maps", systemImage: "arrow.triangle.turn.up.right.diamond") {
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(
                            latitude: hit.object.lat, longitude: hit.object.lon)))
                        item.name = "Series \(hit.object.series) object \(hit.object.id)"
                        item.openInMaps()
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("ride.nearby.openInMaps")
                    Text("The catalogue's pin for the object, not an entrance or parking. Not a stop of this trip; being near it is not a visit or a tick.")
                        .font(.caption).foregroundStyle(Brand.muted)
                }
            }
            .navigationTitle("Not in this trip").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close", action: close).accessibilityIdentifier("ride.nearby.close")
                }
            }
        }
        .presentationDragIndicator(.visible)
        .task(id: hit.id) { full = await ObjectTexts.text(hit.object.id, series: hit.object.series) }
    }

    private var whereText: String {
        if let fix {
            let d = RideApproach.distance(fix.coordinate.latitude, fix.coordinate.longitude, hit.object.lat, hit.object.lon)
            let b = RideApproach.bearing(fix.coordinate.latitude, fix.coordinate.longitude, hit.object.lat, hit.object.lon)
            return "\(RideApproach.distanceText(d)) \(RideApproach.word(b)) of the last fix"
        }
        return "\(RideApproach.distanceText(hit.distance)) off the drawn route"
    }
}
#endif
