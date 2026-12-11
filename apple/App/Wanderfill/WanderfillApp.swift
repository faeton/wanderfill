// Wanderfill for iPhone and iPad. Phase 2: it reads and shows, and writes nothing. It links
// no write code; the map opens straight away, with no splash (section 11.0).
import SwiftUI

@main
struct WanderfillApp: App {
    @State private var model = AppModel()
    #if DEBUG
    @StateObject private var ride: RideModel
    #endif

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-nearbyProbe") {
            // The probe has its own notifications; the trip is never made.
            _ride = StateObject(wrappedValue: RideModel.withTripLog())
        } else {
            // Made at launch, not when the first window is drawn: Done or Later tapped on
            // an alert can start the app in the background, with no window at all, and the
            // answer goes to whoever is listening by then.
            let ride = RideModel.withTripLog()
            _ride = StateObject(wrappedValue: ride)
        }
        #endif
    }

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
