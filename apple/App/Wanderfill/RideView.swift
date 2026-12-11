#if DEBUG
import SwiftUI
import UniformTypeIdentifiers

/// The Trips screen: where its parts go for the width it is given (`LayoutClass`, section
/// 11.7), and its sheets. The parts are `RideMapPane`, `RideStopsList`, `RideControls`,
/// `RideStopDetail` and `RideImportPreview`, each in its own file.
///
/// - `compact` (a phone, the folded Duo): the map over the list, the controls under them, a
///   stop's detail in a sheet that leaves the map usable above it.
/// - `medium` and `wide` (the unfolded Duo, an iPad): the map takes the full height and the
///   trailing column holds the list, the controls, and a stop's detail pushed over the list.
///   The map never sits under a sheet, and the column is on the side of the Duo that stays
///   sharp while it folds.
///
/// Every choice (the stop, whether its detail is open, the day, the camera) is in the model,
/// so a fold moves the same state to its new place.
struct RideView: View {
    @Environment(\.dynamicTypeSize) private var type
    @ObservedObject var model: RideModel
    @ObservedObject private var notifications: ProbeNotifications
    @State private var importing = false
    @Environment(\.scenePhase) private var phase

    init(model: RideModel) {
        self.model = model; notifications = model.notifications
    }
    var body: some View {
        GeometryReader { geo in
            let layout = LayoutClass(width: geo.size.width)
            Group {
                if let plan = model.plan {
                    if layout == .compact {
                        compact(plan, height: geo.size.height)
                    } else {
                        columns(plan)
                    }
                } else {
                    NavigationStack { empty.toolbar { toolbar } }
                }
            }
            .sheet(isPresented: Binding(get: { layout == .compact && model.detailShown && model.selected != nil },
                                        set: { if !$0 && layout == .compact { closeDetail() } })) {
                if let stop = model.selected { RideStopSheet(model: model, stop: stop, close: closeDetail) }
            }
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
        .alert("Trips", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .task { model.load(); await notifications.refresh() }
        .onChange(of: phase) { _, value in if value == .active { Task { await notifications.refresh() } } }
        .tint(Brand.river)
    }

    // MARK: compact

    /// The map takes about a third of the height, so that the list below it shows several
    /// stops with the controls and the tab bar in place.
    private func compact(_ plan: RidePlan, height: CGFloat) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                RideMapPane(model: model, plan: plan)
                    // Smaller at accessibility sizes, where every row is taller.
                    .frame(height: type.isAccessibilitySize ? max(150, height * 0.22) : min(320, max(170, height * 0.3)))
                Divider()
                list(plan)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        }
    }

    // MARK: medium and wide

    private func columns(_ plan: RidePlan) -> some View {
        HStack(spacing: 0) {
            RideMapPane(model: model, plan: plan, bleed: [.top, .bottom, .leading])
            Divider().ignoresSafeArea()
            NavigationStack(path: detailPath) {
                list(plan)
                    .navigationDestination(for: String.self) { id in
                        if let stop = model.stops.first(where: { $0.id == id }) {
                            RideStopDetail(model: model, stop: stop)
                                // Its own Close, trailing: the tab bar floats over the top
                                // of a wide window and covers the column's leading corner,
                                // where the system's Back would be.
                                .toolbar {
                                    ToolbarItem(placement: .topBarTrailing) {
                                        Button("Close", systemImage: "xmark", action: closeDetail)
                                            .accessibilityIdentifier("ride.closeDetail")
                                    }
                                }
                        }
                    }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
            .frame(width: detailColumnWidth)
        }
    }

    /// The pushed detail is the model's selection: Back (or the edge swipe) closes it there.
    private var detailPath: Binding<[String]> {
        Binding(get: { model.detailShown ? model.selectedID.map { [$0] } ?? [] : [] },
                set: { path in if path.isEmpty, model.detailShown { closeDetail() } })
    }

    // MARK: parts

    private func list(_ plan: RidePlan) -> some View {
        RideStopsList(model: model, plan: plan)
            .navigationTitle(plan.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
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

    private var controls: some View {
        RideControls(model: model)
            .background(Brand.sheet)
            // A hairline, not Divider(): inside the columns HStack a Divider stands upright.
            .overlay(alignment: .top) { Rectangle().fill(Brand.contour).frame(height: 0.5) }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Your next trip", systemImage: Tab.trips.symbol)
        } description: { Text("Import a KML to keep its places, route and notes on this phone.") }
        actions: {
            Button("Import KML") { importing = true }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .accessibilityIdentifier("ride.importEmpty")
        }
        .navigationTitle("Trips")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// As before: closing a stop that now belongs to another day than the one shown also
    /// lets the camera go back to the day's stops.
    private func closeDetail() {
        if let stop = model.selected, !model.selectedDay.isEmpty, model.day(for: stop) != model.selectedDay {
            model.focus(nil)
        }
        model.detailShown = false
    }
}
#endif
