#if DEBUG
import SwiftUI

/// The trip log's rows in the stops list (its own Section, or nothing). Filled by the trip log.
struct RideLogSection: View {
    @ObservedObject var model: RideModel

    var body: some View { EmptyView() }
}
#endif
