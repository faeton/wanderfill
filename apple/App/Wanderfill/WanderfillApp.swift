// Wanderfill for iPhone and iPad. Phase 2: it reads and shows, and writes nothing. It links
// no write code; the map opens straight away, with no splash (section 11.0).
import SwiftUI

@main
struct WanderfillApp: App {
    @State private var model = AppModel()
    #if DEBUG
    @StateObject private var ride = RideModel()
    #endif

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-nearbyProbe") {
                NearbyProbe()
            } else {
                #if targetEnvironment(simulator)
                if let posture = Posture.launch {
                    // The posture harness (Posture.swift): the same root in an emulated screen.
                    PostureHost(posture: posture) { AnyView(RootView().environment(model).environmentObject(ride)) }
                } else {
                    RootView().environment(model).environmentObject(ride)
                }
                #else
                RootView().environment(model).environmentObject(ride)
                #endif
            }
            #else
            RootView().environment(model)
            #endif
        }
    }
}
