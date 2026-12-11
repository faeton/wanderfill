import Combine
import Foundation

enum RadarRoute: Hashable {
    case list
    case stop(String)
}

/// The watch app's one model: the day from the phone, the latest fix and heading, the
/// range, and the stops whose wrist alert has been given. The screens read `snapshot`.
///
/// It never changes a stop's progress: Done, Later and To go come from the phone, where
/// the owner taps them. Proximity gives a tap on the wrist and nothing else.
@MainActor final class RadarModel: ObservableObject {
    @Published private(set) var day: WatchDay?
    @Published private(set) var fix: WatchFix?
    @Published private(set) var heading: WatchHeading?
    @Published var rangeIndex = RadarGeometry.defaultRangeIndex
    @Published private(set) var now: Date
    /// Said once on screen when the phone sent something this watch cannot read.
    @Published private(set) var receiveProblem: String?
    /// The screens pushed over the radar: here, so nothing a view holds can lose them.
    @Published var path: [RadarRoute] = []
    private(set) var alerted: Set<String>

    private let fixes: any FixSource
    private let compass: any HeadingSource
    private let haptics: any HapticPlaying
    private let store: WatchDayStore?
    private let clock: () -> Date
    private var ticker: AnyCancellable?

    init(day: WatchDay? = nil, fixes: any FixSource, compass: any HeadingSource, haptics: any HapticPlaying,
         store: WatchDayStore?, clock: @escaping () -> Date = Date.init) {
        self.fixes = fixes; self.compass = compass; self.haptics = haptics; self.store = store; self.clock = clock
        self.now = clock()
        self.day = day ?? store?.loadDay()
        self.alerted = store?.loadAlerted() ?? []
        fixes.onFix = { [weak self] in self?.take($0) }
        compass.onHeading = { [weak self] in self?.heading = $0 }
    }

    var snapshot: RadarSnapshot {
        RadarSnapshot.make(day: day, fix: fix, heading: heading, rangeIndex: rangeIndex, now: now)
    }

    /// While the screen is up: sources on, and a one-second tick so ages keep counting.
    func appear() {
        guard ticker == nil else { return }
        fixes.start(); compass.start()
        ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    func disappear() {
        guard ticker != nil else { return }
        fixes.stop(); compass.stop(); ticker = nil
    }

    func tick() { now = clock() }

    func take(_ fix: WatchFix) {
        self.fix = fix
        now = clock()
        guard let day else { return }
        let due = WatchAlertGate.due(day, fix: fix, now: now, alerted: alerted)
        guard !due.isEmpty else { return }
        // One tap for several stops at once, as the phone sends one notification for them.
        alerted.formUnion(due.map(\.id))
        haptics.stopNearby()
        store?.save(day: day, alerted: alerted)
    }

    func receive(_ result: Result<WatchDay, WatchDayError>) {
        switch result {
        case .success(let new):
            alerted = WatchAlertGate.carryOver(alerted, from: day, to: new)
            day = new; receiveProblem = nil
            store?.save(day: new, alerted: alerted)
        case .failure(.newerVersion):
            receiveProblem = "The phone sent a newer format: update the watch app"
        case .failure:
            receiveProblem = "The phone's stops could not be read"
        }
    }

    func stop(id: String) -> WatchStop? { day?.stops.first { $0.id == id } }

    func crown(_ value: Double) {
        let i = RadarGeometry.rangeIndex(Int(value.rounded()))
        if i != rangeIndex { rangeIndex = i }
    }
}
