#if DEBUG
import SwiftUI

/// Distance, direction and conditions of a stop in its detail (its own Section, or nothing).
struct RideApproachSection: View {
    @ObservedObject var model: RideModel
    let stop: RideStop
    var body: some View { EmptyView() }
}
#endif
