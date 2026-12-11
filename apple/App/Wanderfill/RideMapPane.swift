#if DEBUG
import SwiftUI

/// The trip's map with what floats on it: the offline note and the two camera buttons.
struct RideMapPane: View {
    @ObservedObject var model: RideModel
    let plan: RidePlan

    var body: some View {
        RideMap(plan: model.visiblePlan ?? plan, offlineMap: model.offlineMap, progress: model.saved.progress,
                selected: model.selected, cameraRequest: model.cameraRequest,
                showPosition: model.showPosition, location: model.fix, running: model.running) { id in
            model.selectedID = id; model.detailShown = true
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
}
#endif
