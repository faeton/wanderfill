#if DEBUG
import SwiftUI
import UniformTypeIdentifiers

/// The Trips screen: where its parts go for the width it is given, and its sheets.
/// The parts are `RideMapPane`, `RideStopsList`, `RideControls`, `RideStopDetail` and
/// `RideImportPreview`, each in its own file.
struct RideView: View {
    @ObservedObject var model: RideModel
    @ObservedObject private var notifications: ProbeNotifications
    @State private var importing = false
    @Environment(\.scenePhase) private var phase

    init(model: RideModel) {
        self.model = model; notifications = model.notifications
    }
    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                if let plan = model.plan {
                    if geo.size.width >= 650 {
                        HStack(spacing: 0) {
                            RideMapPane(model: model, plan: plan)
                            RideStopsList(model: model, plan: plan).frame(width: 360)
                        }
                    } else {
                        VStack(spacing: 0) {
                            RideMapPane(model: model, plan: plan).frame(height: max(150, geo.size.height * 0.4))
                            RideStopsList(model: model, plan: plan)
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
                    // Lane B: import from Files or the clipboard into the same preview, or share
                    // the trip's status for an agent to revise. Paste reads only on its tap.
                    Menu {
                        Button("Import from Files", systemImage: "folder") { importing = true }
                            .disabled(model.running).accessibilityIdentifier("ride.importFile")
                        Section("Paste KML") {
                            PasteButton(payloadType: String.self) { texts in
                                Task { @MainActor in model.preparePaste(texts.first) }
                            }.disabled(model.running).accessibilityIdentifier("ride.pasteKML")
                        }
                        if let status = model.tripStatus {
                            ShareLink(item: status.text, subject: Text("Trip status"),
                                      preview: SharePreview(status.summary)) {
                                Label("Share trip status", systemImage: "square.and.arrow.up")
                            }.accessibilityIdentifier("ride.shareStatus")
                        }
                    } label: {
                        Label("Trip file", systemImage: "square.and.arrow.down")
                    }.accessibilityIdentifier("ride.fileMenu")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.plan != nil { RideControls(model: model).padding(10).background(.regularMaterial) }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [UTType(filenameExtension: "kml") ?? .xml, .xml]) { result in
                switch result {
                case .success(let url): model.prepareImport(url)
                case .failure(let error): model.error = error.localizedDescription
                }
            }
            .sheet(isPresented: Binding(get: { model.preview != nil }, set: { if !$0 { model.cancelImport() } })) {
                RideImportPreview(model: model)
            }
            .sheet(isPresented: $model.detailShown) {
                if let stop = model.selected { RideStopDetail(model: model, stop: stop) }
            }
            .alert("Trips", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("OK") { model.error = nil }
            } message: { Text(model.error ?? "") }
            .task { model.load(); await notifications.refresh() }
            .onChange(of: phase) { _, value in if value == .active { Task { await notifications.refresh() } } }
        }
        .tint(Brand.river)
    }
}
#endif
