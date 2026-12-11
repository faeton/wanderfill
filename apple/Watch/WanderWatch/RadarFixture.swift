#if DEBUG
import Foundation

/// Invented stops around -27.1, -109.4 and an injected position, so the watch app shows
/// every state on a simulator with no phone. Only with `-scenario <name>` on launch: a
/// Debug build on a real watch never shows made-up stops by itself.
enum RadarFixture {
    static let centre = WatchFixtureDay.centre
    static func day(now: Date) -> WatchDay { WatchFixtureDay.day(now: now) }

    /// What a scenario puts on screen.
    struct Scenario {
        var day: WatchDay?
        var fix: WatchFix?
        var heading: WatchHeading?
        var route: RadarRoute?
        var rangeIndex = RadarGeometry.defaultRangeIndex
    }

    static func scenario(_ name: String, now: Date) -> Scenario {
        let day = day(now: now)
        let fresh = WatchFix(point: centre, accuracy: 8, timestamp: now)
        let facing = WatchHeading(degrees: 30, accuracy: 10)
        var s = Scenario(day: day, fix: fresh, heading: facing)
        switch name {
        case "northup": s.heading = nil
        case "calibrate": s.heading = WatchHeading(degrees: 30, accuracy: 70)
        case "stale": s.fix?.timestamp = now.addingTimeInterval(-50)
        case "coarse": s.fix?.accuracy = 120
        case "lost": s.fix?.timestamp = now.addingTimeInterval(-400)
        case "nofix": s.fix = nil
        case "notrip": s.day = nil
        case "alldone":
            s.day?.stops = day.stops.map { var x = $0; x.progress = .done; return x }
        case "inside":
            // 60 m south of North platform: inside the 100 m alert radius.
            s.fix?.point = WatchPoint(latitude: centre.latitude + 0.0021 - 0.00054, longitude: centre.longitude + 0.0002)
            s.rangeIndex = 0
        case "wide": s.rangeIndex = 5
        case "list": s.route = .list
        case "detail": s.route = .stop("fixture:1")
        default: break
        }
        return s
    }
}

/// Feeds the scenario's fix and heading. The fix keeps the age it was given at launch
/// (a fresh one is sent again every few seconds, as a GPS would), so a screen stays in
/// its state however long it is looked at.
final class InjectedSource: FixSource, HeadingSource {
    var onFix: ((WatchFix) -> Void)?
    var onHeading: ((WatchHeading?) -> Void)?
    private let fix: WatchFix?
    private let age: TimeInterval
    private let heading: WatchHeading?
    private var timer: Timer?
    init(fix: WatchFix?, heading: WatchHeading?, now: Date) {
        self.fix = fix; self.heading = heading
        age = fix.map { now.timeIntervalSince($0.timestamp) } ?? 0
    }
    func start() {
        onHeading?(heading)
        guard fix != nil, timer == nil else { return }
        send()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.send() }
        }
    }
    private func send() {
        guard var f = fix else { return }
        f.timestamp = Date().addingTimeInterval(-age)
        onFix?(f)
    }
    func stop() { timer?.invalidate(); timer = nil }
}
#endif
