// Wanderfill for iPhone and iPad. Phase 2: it reads and shows, and writes nothing. It links
// no write code; the map opens straight away, with no splash (section 11.0).
import SwiftUI

@main
struct WanderfillApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
        }
    }
}
