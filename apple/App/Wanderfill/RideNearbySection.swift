#if DEBUG
import SwiftUI

/// Series objects near the route that are not stops (its own Section, or nothing).
struct RideNearbySection: View {
    @ObservedObject var model: RideModel

    var body: some View { EmptyView() }
}
#endif
