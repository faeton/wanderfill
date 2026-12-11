#if DEBUG
import SwiftUI

/// A stop's proof photo in its detail (its own Section, or nothing).
struct RideProofSection: View {
    @ObservedObject var model: RideModel
    let stop: RideStop
    var body: some View { EmptyView() }
}
#endif
