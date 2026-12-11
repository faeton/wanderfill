// Wanderfill for iPhone and iPad. Phase 2: it reads and shows, and writes nothing. It links
// no write code; the map opens straight away, with no splash (section 11.0).
import SwiftUI

@main
struct WanderfillApp: App {
    @State private var model = AppModel()
    #if DEBUG
    @StateObject private var ride = RideModel.withTripLog()
    #endif

    #if DEBUG
    private var debugRoot: some View {
        RootView().environment(model)
            .environmentObject(ride)
            // A trip alert was opened: show Trips, where its stop's detail opens.
            .onReceive(ride.alerts.opened) { model.tab = .trips }
    }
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
                    PostureHost(posture: posture) { AnyView(debugRoot) }
                } else {
                    debugRoot
                }
                #else
                debugRoot
                #endif
            }
            #else
            RootView().environment(model)
            #endif
        }
    }
}
