#if DEBUG
import SwiftUI

/// A stop row's glance at its proof photos: ready, partial, or nothing. Local only, and
/// separate from Done: neither sets nor needs the other.
struct RideProofBadge: View {
    let stop: RideStop
    @ObservedObject private var store: RideProofStore

    init(model: RideModel, stop: RideStop) {
        self.stop = stop
        store = RideProofStore.shared(for: model.directory)
    }

    var body: some View {
        switch store.file.status(of: stop) {
        case .ready:
            Label("Proof ready", systemImage: "checkmark.seal.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(Brand.river)
                .accessibilityLabel("Proof ready, on this phone only")
                .accessibilityIdentifier("ride.proofBadge.\(stop.order)")
        case .partial:
            Label("Proof partial", systemImage: "seal")
                .font(.caption).foregroundStyle(Brand.muted)
                .accessibilityLabel("Proof partial: a photo or the notes tick is missing")
                .accessibilityIdentifier("ride.proofBadge.\(stop.order)")
        case .none:
            EmptyView()
        }
    }
}
#endif
