#if DEBUG
import SwiftUI

/// The trip's map with what floats on it: what it is (a sketch, and whether the detailed map
/// is saved), the camera buttons stacked at the bottom-trailing corner, and the attribution.
/// The camera fits and centres in what those leave free (`RideMap.overlayInsets`), so no pin
/// sits under a control.
struct RideMapPane: View {
    @ObservedObject var model: RideModel
    let plan: RidePlan
    /// Edges on which the map runs under the system's bars; its controls stay inside.
    var bleed: Edge.Set = []

    /// The camera buttons' column: 44 pt buttons, 8 pt apart, 8 pt from the edges.
    private static let button: CGFloat = 44, gap: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let safe = geo.safeAreaInsets
            ZStack {
                RideMap(plan: model.visiblePlan ?? plan, offlineMap: model.offlineMap, progress: model.saved.progress,
                        selected: model.selected, cameraRequest: model.cameraRequest, revision: model.mapRevision,
                        showPosition: model.showPosition, location: model.fix, running: model.running,
                        overlayInsets: overlayInsets(safe), savedCamera: model.mapCamera,
                        onCamera: { model.mapCamera = $0 }) { id in
                    model.selectedID = id; model.detailShown = true
                }
                .id(identity)
                .ignoresSafeArea(edges: bleed)
                // Labels on a map, sized for it: the insets above assume this cap, and the
                // same words are in the list at any size.
                overlays.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
    }

    /// A new map (and style) only for a new trip or a revised file; a new day or a new
    /// selection moves the camera.
    private var identity: String {
        "\(model.planToken)|\(plan.title)|\(plan.places.count)|\(plan.routes.count)|\(plan.polygons.count)|\(plan.places.first?.id ?? "")"
    }

    /// What floats over the map, measured from the map view's own edges (it runs under the
    /// bars on the `bleed` edges): the caption at the top, the buttons' strip on the trailing
    /// side, the attribution at the bottom.
    private func overlayInsets(_ safe: EdgeInsets) -> UIEdgeInsets {
        let top = bleed.contains(.top) ? safe.top : 0
        let bottom = bleed.contains(.bottom) ? safe.bottom : 0
        let leading = bleed.contains(.leading) ? safe.leading : 0
        let trailing = bleed.contains(.trailing) ? safe.trailing : 0
        return UIEdgeInsets(top: top + Self.gap + 28, left: leading,
                            bottom: bottom + 22, right: trailing + Self.gap + Self.button)
    }

    private var overlays: some View {
        ZStack {
            if model.visibleStops.isEmpty {
                Text("No stops on \(model.dayTitle(model.selectedDay))")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .foregroundStyle(Brand.ink)
                    .background(Brand.sheet, in: Capsule())
                    .accessibilityIdentifier("ride.mapEmpty")
            }
            VStack(spacing: 0) {
                HStack {
                    // Solid, so that it reads over any part of the map (the audit's contrast check).
                    Label(model.offlineMap == nil ? "Sketch · no detailed map" : "Sketch · map offline",
                          systemImage: model.offlineMap == nil ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.caption.weight(.medium)).foregroundStyle(Brand.ink)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .fixedSize()
                        .background(Brand.sheet, in: Capsule())
                        .overlay(Capsule().stroke(Brand.contour, lineWidth: 0.5))
                        .accessibilityIdentifier("ride.mapCaption")
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                // The camera buttons by the thumb, at the bottom-trailing corner, stacked so
                // that they take a narrow strip of the map rather than a row of it.
                HStack(alignment: .bottom) {
                    Text("© OpenStreetMap · Protomaps")
                        .font(.caption2).foregroundStyle(Brand.ink)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Brand.sheet.opacity(0.9), in: RoundedRectangle(cornerRadius: 4))
                        .accessibilityLabel("Map data © OpenStreetMap contributors, Protomaps")
                    Spacer()
                    VStack(spacing: Self.gap) {
                        if model.running {
                            mapButton("My position", "location.fill", id: "ride.myPosition") { model.locate() }
                                .disabled(model.fix == nil)
                        }
                        mapButton("Show all stops", "arrow.up.left.and.arrow.down.right", id: "ride.fitAll") { model.focus(nil) }
                    }
                }
            }
            .padding(Self.gap)
        }
    }

    private func mapButton(_ title: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: Self.button, height: Self.button)
                .background(Brand.sheet, in: Circle())
                .overlay(Circle().stroke(Brand.contour, lineWidth: 0.5))
        }
        .foregroundStyle(Brand.river)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}
#endif
