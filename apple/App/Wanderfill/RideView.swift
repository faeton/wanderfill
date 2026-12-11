#if DEBUG
import MapKit
import SwiftUI
import UniformTypeIdentifiers

struct RideView: View {
    @ObservedObject var model: RideModel
    @ObservedObject private var notifications: ProbeNotifications
    @State private var importing = false
    @State private var details = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL

    init(model: RideModel) {
        self.model = model; notifications = model.notifications
    }
    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                if let plan = model.plan {
                    if geo.size.width >= 650 {
                        HStack(spacing: 0) { map(plan); stops(plan).frame(width: 360) }
                    } else {
                        VStack(spacing: 0) {
                            map(plan).frame(height: max(150, geo.size.height * 0.4))
                            stops(plan)
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label("Your next trip", systemImage: Tab.trips.symbol)
                    } description: { Text("Import a KML to keep its places, route and notes on this phone.") }
                    actions: { Button("Import KML") { importing = true } }
                }
            }
            .navigationTitle("Trips")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Import KML", systemImage: "square.and.arrow.down") { importing = true }
                        .disabled(model.running)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.plan != nil { controls.padding(10).background(.regularMaterial) }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [UTType(filenameExtension: "kml") ?? .xml, .xml]) { result in
                switch result {
                case .success(let url): model.prepareImport(url)
                case .failure(let error): model.error = error.localizedDescription
                }
            }
            .sheet(isPresented: Binding(get: { model.preview != nil }, set: { if !$0 { model.cancelImport() } })) {
                importPreview
            }
            .sheet(isPresented: $details) { if let stop = model.selected { detail(stop) } }
            .alert("Trips", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("OK") { model.error = nil }
            } message: { Text(model.error ?? "") }
            .task { model.load(); await notifications.refresh() }
            .onChange(of: phase) { _, value in if value == .active { Task { await notifications.refresh() } } }
        }
        .tint(Brand.river)
    }

    private func map(_ plan: RidePlan) -> some View {
        RideMap(plan: model.visiblePlan ?? plan, offlineMap: model.offlineMap, progress: model.saved.progress,
                selected: model.selected, cameraRequest: model.cameraRequest,
                showPosition: model.showPosition, location: model.fix, running: model.running) { id in
            model.selectedID = id; details = true
        }
        .id(model.mapRevision)
        .overlay {
            if model.visibleStops.isEmpty { Text("No stops assigned to this day").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) }
        }
        .overlay(alignment: .topLeading) {
            Text(model.offlineMap == nil ? "Places saved · detailed map missing" : "Map saved offline")
                .font(.caption).padding(7).background(.regularMaterial, in: Capsule()).padding(8)
        }
        .overlay(alignment: .bottomTrailing) {
            HStack {
                Button("All stops", systemImage: "arrow.up.left.and.arrow.down.right") { model.focus(nil) }
                Button("My position", systemImage: "location.fill") { model.locate() }.disabled(model.fix == nil)
            }
            .labelStyle(.iconOnly).buttonStyle(.borderedProminent).padding(8).padding(.bottom, 30)
        }
    }
    private func stops(_ plan: RidePlan) -> some View {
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
                    Button {
                        model.focus(stop); details = true
                    } label: {
                        HStack(alignment: .top) {
                            Text("\(stop.order)").font(.headline).frame(width: 25)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(stop.name).foregroundStyle(.primary)
                                Text(stop.isReference ? "Area / event label · no alert" : model.progress(stop).rawValue)
                                    .font(.caption).foregroundStyle(.secondary)
                                if model.selectedDay.isEmpty { Text(model.dayTitle(model.day(for: stop))).font(.caption).foregroundStyle(.secondary) }
                                if let fix = model.fix {
                                    Text(stop.distance(from: fix).formatted(.number.precision(.fractionLength(0))) + " m away")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            if model.saved.notified.contains(stop.id) { Image(systemName: "bell.badge").accessibilityLabel("Alert sent") }
                        }
                    }.accessibilityIdentifier("ride.stop.\(stop.order)")
                }
            }
            if model.selectedDay != model.tripDays[1] {
                Section {
                    Button("Move unfinished to \(model.dayTitle(model.tripDays[1]))", systemImage: "calendar.badge.clock") {
                        model.moveUnfinishedToSecondDay()
                    }.disabled(model.running).accessibilityIdentifier("ride.moveRemaining")
                }
            }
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
    private var controls: some View {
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
                        .disabled(!notifications.enabled || model.selectedDay.isEmpty || !model.visibleStops.contains { !$0.isReference && model.progress($0) == .pending })
                        .accessibilityIdentifier("ride.start")
                }
                Spacer()
                Picker("Alert distance", selection: Binding(get: { model.saved.radius }, set: { model.setRadius($0) })) {
                    ForEach([20.0, 50, 100, 200], id: \.self) { Text("\(Int($0)) m").tag($0) }
                }.pickerStyle(.menu).disabled(model.running)
                Button { Task { await notifications.sendTest() } } label: { Image(systemName: "bell") }
                    .accessibilityLabel("Send test notification").disabled(!notifications.enabled)
            }
            Text(model.gpsStatus).font(.caption).accessibilityIdentifier("ride.status")
            if let error = notifications.lastError { Text(error).font(.caption).foregroundStyle(.red) }
            Text(model.running ? "Screen may be locked. Keep the app running; Stop ends GPS."
                 : "One alert per stop. Done and Later are muted; To go enables another alert.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
    private func detail(_ stop: RideStop) -> some View {
        NavigationStack {
            List {
                Section {
                    Text(stop.name).font(.headline)
                    Picker("Trip day", selection: Binding(get: { model.day(for: stop) }, set: { model.assign(stop, to: $0) })) {
                        ForEach(model.tripDays, id: \.self) { Text(model.dayTitle($0)).tag($0) }
                    }.pickerStyle(.segmented).disabled(model.running).accessibilityIdentifier("ride.assignDay")
                    if stop.isReference { Text("An area or event label, not an arrival point. Alerts are off.") }
                    if !stop.isReference {
                        Picker("Trip progress", selection: Binding(get: { model.progress(stop) }, set: { model.setProgress($0, for: stop) })) {
                            ForEach(RideProgress.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).accessibilityIdentifier("ride.progress")
                    }
                    Text("Saved on this phone. Does not mark a NomadMania visit.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(stop.places) { place in
                    Section(place.displayName) {
                        Text(place.notes).textSelection(.enabled)
                        Text(String(format: "%.5f, %.5f", place.coordinate.latitude, place.coordinate.longitude))
                            .font(.caption.monospaced()).textSelection(.enabled)
                        if !place.isReference {
                            Button("Open this point in Maps", systemImage: "arrow.triangle.turn.up.right.diamond") {
                                let item = MKMapItem(placemark: MKPlacemark(coordinate: place.coordinate.coordinate))
                                item.name = place.name; item.openInMaps()
                            }
                            Text("Object pin from the KML; it may not be the entrance or parking.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Stop \(stop.order)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") {
                        if !model.selectedDay.isEmpty && model.day(for: stop) != model.selectedDay { model.focus(nil) }
                        details = false
                    }
                }
            }
        }
    }
    private var importPreview: some View {
        NavigationStack {
            if let plan = model.preview {
                List {
                    Text(plan.title).font(.headline)
                    Text("\(plan.places.count) places · \(plan.stops.count) stops · \(plan.routes.count) routes")
                    Text("\(plan.polygons.count) park polygons · \(plan.stops.filter(\.isReference).count) area / event labels")
                    Text("Replaces the active route. Progress is kept for matching place IDs.")
                    ForEach(Array(plan.warnings.enumerated()), id: \.offset) { _, warning in Text(warning) }
                    ForEach(plan.stops) { Text("\($0.order). \($0.name)") }
                }
                .navigationTitle("Import preview").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.cancelImport() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save trip") { model.confirmImport() } }
                }
            }
        }
    }
}
#endif
