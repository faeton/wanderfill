#if DEBUG
import SwiftUI

/// What a chosen KML holds, shown before it replaces the active trip.
struct RideImportPreview: View {
    @ObservedObject var model: RideModel

    var body: some View {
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
