import XCTest
@testable import WanderWatch

final class RadarRulesTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let centre = WatchPoint(latitude: -27.1, longitude: -109.4)

    private func fix(age: TimeInterval = 0, accuracy: Double = 8, at point: WatchPoint? = nil) -> WatchFix {
        WatchFix(point: point ?? centre, accuracy: accuracy, timestamp: t0.addingTimeInterval(-age))
    }

    // MARK: what the radar may say about the position

    func testFixQualityBoundaries() {
        XCTAssertEqual(FixQuality.of(nil, now: t0), .none)
        XCTAssertEqual(FixQuality.of(fix(age: 30, accuracy: 30), now: t0), .live(accuracy: 30))
        XCTAssertEqual(FixQuality.of(fix(accuracy: 31), now: t0), .coarse(accuracy: 31))
        XCTAssertEqual(FixQuality.of(fix(age: 31), now: t0), .stale(age: 31))
        XCTAssertEqual(FixQuality.of(fix(age: 120), now: t0), .stale(age: 120))
        XCTAssertEqual(FixQuality.of(fix(age: 121), now: t0), .lost(age: 121))
        XCTAssertEqual(FixQuality.of(fix(accuracy: 301), now: t0), .unusable(accuracy: 301))
        XCTAssertEqual(FixQuality.of(fix(accuracy: -1), now: t0), .unusable(accuracy: -1))
        // A fix from the future (a clock off) ages the same way.
        XCTAssertEqual(FixQuality.of(fix(age: -200), now: t0), .lost(age: 200))
    }

    func testOnlyALiveFixIsDrawnAtFullStrength() {
        XCTAssertFalse(FixQuality.live(accuracy: 5).dimmed)
        XCTAssertNil(FixQuality.live(accuracy: 5).note)
        for q in [FixQuality.coarse(accuracy: 80), .stale(age: 45)] {
            XCTAssertTrue(q.drawsDots); XCTAssertTrue(q.dimmed); XCTAssertNotNil(q.note)
        }
        for q in [FixQuality.none, .lost(age: 400), .unusable(accuracy: 900)] {
            XCTAssertFalse(q.drawsDots); XCTAssertNotNil(q.note)
        }
        XCTAssertEqual(FixQuality.stale(age: 45).note, "Fix 45 s old")
        XCTAssertEqual(FixQuality.lost(age: 400).note, "No fix for 7 min")
        XCTAssertEqual(FixQuality.coarse(accuracy: 80).note, "Rough fix ±80 m")
    }

    func testHeadingModes() {
        XCTAssertEqual(HeadingMode.of(nil), .northUp(reason: .noCompass))
        XCTAssertEqual(HeadingMode.of(WatchHeading(degrees: 30, accuracy: -1)), .northUp(reason: .uncalibrated))
        XCTAssertEqual(HeadingMode.of(WatchHeading(degrees: 30, accuracy: 46)), .northUp(reason: .uncalibrated))
        XCTAssertEqual(HeadingMode.of(WatchHeading(degrees: 390, accuracy: 10)), .headingUp(degrees: 30, rough: false))
        XCTAssertEqual(HeadingMode.of(WatchHeading(degrees: 30, accuracy: 30)), .headingUp(degrees: 30, rough: true))
        XCTAssertEqual(HeadingMode.northUp(reason: .noCompass).note, "North-up")
        XCTAssertNil(HeadingMode.headingUp(degrees: 3, rough: false).note)
    }

    // MARK: the wrist alert: once per pending stop, the phone's fix rule

    private func day(_ stops: [WatchStop], radius: Double = 100, on key: String = "2027-01-02") -> WatchDay {
        WatchDay(day: key, title: "t", alertRadius: radius, sentAt: t0, stops: stops)
    }
    private func stop(_ id: String, dlat: Double, _ progress: WatchProgress = .pending) -> WatchStop {
        WatchStop(id: id, order: 1, name: id, points: [WatchPoint(latitude: -27.1 + dlat, longitude: -109.4)],
                  notes: "", progress: progress)
    }

    func testDueOnlyForPendingStopsWithinTheRadiusOnAGoodFix() {
        let d = day([stop("near", dlat: 0.0008), stop("far", dlat: 0.0020),
                     stop("done", dlat: 0.0001, .done), stop("later", dlat: 0.0001, .later)])
        XCTAssertEqual(WatchAlertGate.due(d, fix: fix(), now: t0, alerted: []).map(\.id), ["near"])
        XCTAssertEqual(WatchAlertGate.due(d, fix: fix(), now: t0, alerted: ["near"]).map(\.id), [])
        // The phone's limits: 20 m and 15 s.
        XCTAssertEqual(WatchAlertGate.due(d, fix: fix(accuracy: 21), now: t0, alerted: []).count, 0)
        XCTAssertEqual(WatchAlertGate.due(d, fix: fix(age: 16), now: t0, alerted: []).count, 0)
        XCTAssertEqual(WatchAlertGate.due(d, fix: fix(accuracy: -1), now: t0, alerted: []).count, 0)
        XCTAssertEqual(WatchAlertGate.due(d, fix: fix(age: 15, accuracy: 20), now: t0, alerted: []).count, 1)
    }

    func testTheRadiusIsTheNearestPointOfAStop() {
        var twin = stop("twin", dlat: 0.0030)
        twin.points.append(WatchPoint(latitude: -27.1 + 0.0005, longitude: -109.4))
        XCTAssertEqual(WatchAlertGate.due(day([twin]), fix: fix(), now: t0, alerted: []).map(\.id), ["twin"])
    }

    func testCarryOverReArmsAStopSetBackToGo() {
        let old = day([stop("a", dlat: 0), stop("b", dlat: 0), stop("c", dlat: 0, .done)])
        // a stays pending: keeps its alert. b went Done: dropped. c came back To go: re-armed.
        let new = day([stop("a", dlat: 0), stop("b", dlat: 0, .done), stop("c", dlat: 0)])
        XCTAssertEqual(WatchAlertGate.carryOver(["a", "b", "c"], from: old, to: new), ["a"])
        // A new day starts clean, and so does a first day.
        XCTAssertEqual(WatchAlertGate.carryOver(["a"], from: old, to: day([stop("a", dlat: 0)], on: "2027-01-03")), [])
        XCTAssertEqual(WatchAlertGate.carryOver(["a"], from: nil, to: new), [])
    }
}
