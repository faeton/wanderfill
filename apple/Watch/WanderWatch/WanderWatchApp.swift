import SwiftUI

/// Wanderfill on the wrist: a radar of the day's planned stops, sent by the phone.
/// It reads; it never marks a stop and never says that a place was visited.
@main struct WanderWatchApp: App {
    @StateObject private var model: RadarModel
    private let receiver: WatchDayReceiver?

    init() {
        let made = Self.makeModel()
        _model = StateObject(wrappedValue: made.model)
        receiver = made.receiver
        receiver?.activate()
    }

    @MainActor private static func makeModel() -> (model: RadarModel, receiver: WatchDayReceiver?) {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-scenario"), i + 1 < args.count {
            let now = Date()
            let s = RadarFixture.scenario(args[i + 1], now: now)
            let source = InjectedSource(fix: s.fix, heading: s.heading, now: now)
            let model = RadarModel(day: s.day, fixes: source, compass: source, haptics: WristHaptics(), store: nil)
            model.rangeIndex = s.rangeIndex
            if let route = s.route { model.path = [route] }
            return (model, nil)
        }
        #endif
        let location = WatchLocation()
        let model = RadarModel(fixes: location, compass: location, haptics: WristHaptics(), store: WatchDayStore())
        let receiver = WatchDayReceiver { [weak model] in model?.receive($0) }
        return (model, receiver)
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}

struct RootView: View {
    @ObservedObject var model: RadarModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack(path: $model.path) {
            RadarScreen(model: model)
                .navigationDestination(for: RadarRoute.self) { route in
                    switch route {
                    case .list: StopListScreen(model: model)
                    case .stop(let id): StopDetailScreen(model: model, id: id)
                    }
                }
        }
        // GPS and compass only while the app is in front: the wrist down stops them.
        .onChange(of: phase, initial: true) { _, now in
            if now == .active { model.appear() } else { model.disappear() }
        }
        .overlay(alignment: .bottom) {
            if let problem = model.receiveProblem {
                Text(problem).font(.footnote).foregroundStyle(.black).padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(WatchPalette.warn))
            }
        }
    }
}
