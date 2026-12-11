#if DEBUG
import MapKit
import SwiftUI

/// One stop: its state first (what is tapped while standing there), then its day, then each
/// of its places with the imported notes. One view, placed by `RideView`: in a sheet in
/// `compact`, pushed in the trailing column in `medium` and `wide` (section 11.7).
struct RideStopDetail: View {
    @ObservedObject var model: RideModel
    let stop: RideStop

    var body: some View {
        List {
            Section {
                Text(stop.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                if let fix = model.fix {
                    Text(RideStopsList.distance(stop.distance(from: fix)) + " · GPS ±\(Int(fix.horizontalAccuracy)) m")
                        .font(.subheadline).foregroundStyle(Brand.muted)
                }
                if stop.isReference {
                    Text("An area or event label, not an arrival point. Alerts are off.")
                } else {
                    Picker("Trip progress", selection: Binding(get: { model.progress(stop) }, set: { model.setProgress($0, for: stop) })) {
                        ForEach(RideProgress.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).controlSize(.large)
                    .accessibilityIdentifier("ride.progress")
                }
                LabeledContent("Day") {
                    Picker("Trip day", selection: Binding(get: { model.day(for: stop) }, set: { model.assign(stop, to: $0) })) {
                        ForEach(model.tripDays, id: \.self) { Text(model.dayTitle($0)).tag($0) }
                    }
                    .pickerStyle(.segmented).controlSize(.large).fixedSize()
                    .disabled(model.running)
                    .accessibilityIdentifier("ride.assignDay")
                }
                Text("Saved on this phone. Does not mark a NomadMania visit.").font(.footnote).foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            RideApproachSection(model: model, stop: stop)
            RideProofSection(model: model, stop: stop)
            ForEach(stop.places) { place in
                Section(place.displayName) {
                    Text(place.notes).textSelection(.enabled)
                    Text(String(format: "%.5f, %.5f", place.coordinate.latitude, place.coordinate.longitude))
                        .font(.footnote.monospaced()).textSelection(.enabled)
                    if !place.isReference {
                        Button("Open this point in Maps", systemImage: "arrow.triangle.turn.up.right.diamond") {
                            let item = MKMapItem(placemark: MKPlacemark(coordinate: place.coordinate.coordinate))
                            item.name = place.name; item.openInMaps()
                        }
                        .frame(minHeight: 44)
                        Text("Object pin from the KML; it may not be the entrance or parking.").font(.footnote).foregroundStyle(Brand.muted)
                    }
                }
            }
        }
        .navigationTitle("Stop \(stop.order)").navigationBarTitleDisplayMode(.inline)
    }
}

/// The detail as a sheet (`compact`): its grabber, Close where the layout puts it, a swipe
/// down, and the map still usable above it at the medium height.
struct RideStopSheet: View {
    @ObservedObject var model: RideModel
    @Environment(AppModel.self) private var app
    let stop: RideStop
    let close: () -> Void

    var body: some View {
        NavigationStack {
            RideStopDetail(model: model, stop: stop)
                .toolbar {
                    if app.chrome == .top {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Close", action: close).accessibilityIdentifier("ride.closeDetail")
                        }
                    }
                }
        }
        // Where the system takes a side (the folded Duo) its navigation bar leaves a sheet
        // that is scrolled at the large detent, and Close with it: there Close is in the
        // side's empty lower part, as on the Explore map's sheet (ChromePlacement, 11.7).
        .overlay {
            if app.chrome != .top {
                CornerControl {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(Brand.atlas, in: Circle())
                    }
                    .foregroundStyle(Brand.ink)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("ride.closeDetail")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
        // Solid: the notes must read as well as on paper, whatever the map shows behind.
        .presentationBackground(Brand.sheet)
    }
}
#endif
