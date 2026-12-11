#if DEBUG
import MapKit
import SwiftUI

/// One stop: its day, its state, and each of its places with the imported notes.
struct RideStopDetail: View {
    @ObservedObject var model: RideModel
    let stop: RideStop

    var body: some View {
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
                RideApproachSection(model: model, stop: stop)
                RideProofSection(model: model, stop: stop)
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
                        model.detailShown = false
                    }
                }
            }
        }
    }
}
#endif
