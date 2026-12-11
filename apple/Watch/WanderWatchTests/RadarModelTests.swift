import XCTest
@testable import WanderWatch

@MainActor final class FakeSource: FixSource, HeadingSource {
    var onFix: ((WatchFix) -> Void)?
    var onHeading: ((WatchHeading?) -> Void)?
    var started = 0
    func start() { started += 1 }
    func stop() {}
}

@MainActor final class FakeHaptics: HapticPlaying {
    var taps = 0
    func stopNearby() { taps += 1 }
}

@MainActor final class RadarModelTests: XCTestCase {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let centre = WatchFixtureDay.centre

    private func model(day: WatchDay?, store: WatchDayStore? = nil) -> (RadarModel, FakeSource, FakeHaptics) {
        let source = FakeSource(), haptics = FakeHaptics()
        let m = RadarModel(day: day, fixes: source, compass: source, haptics: haptics, store: store,
                           clock: { [unowned self] in self.now })
        return (m, source, haptics)
    }

    private func at(_ dlat: Double, _ dlon: Double = 0.0002, age: TimeInterval = 0, accuracy: Double = 5) -> WatchFix {
        WatchFix(point: WatchPoint(latitude: centre.latitude + dlat, longitude: centre.longitude + dlon),
                 accuracy: accuracy, timestamp: now.addingTimeInterval(-age))
    }

    func testTheFixtureCrossesWithoutItsLabelAndPlacesThePendingStops() {
        let day = WatchFixtureDay.day(now: now)
        XCTAssertFalse(day.stops.contains { $0.name == "Park area" }, "area labels never cross")
        let snap = RadarSnapshot.make(day: day, fix: at(0, 0), heading: WatchHeading(degrees: 0, accuracy: 5),
                                      rangeIndex: 2, now: now)
        XCTAssertEqual(snap.status, .radar)
        XCTAssertEqual(snap.setAside, 2, "Done and Later are counted, not drawn")
        XCTAssertFalse((snap.dots + snap.marks).contains { $0.name == "Bay lookout" || $0.name == "Old wall" })
        XCTAssertEqual(snap.nearest?.name, "North platform")
        XCTAssertEqual(snap.nearest?.line, "North platform · 230 m")
        XCTAssertEqual(snap.dots.filter(\.nearest).count, 1)
        // 500 m range: platform, cave and twin stones inside; crater, quarry, spring on the rim.
        XCTAssertEqual(Set(snap.dots.map(\.name)), ["North platform", "Lava cave"])
        XCTAssertEqual(Set(snap.marks.map(\.name)), ["Crater rim", "Twin stones", "Quarry trail", "Hill spring"])
        XCTAssertTrue(snap.notes.isEmpty)
    }

    func testTheDialTurnsWithTheHeading() {
        let day = WatchFixtureDay.day(now: now)
        // Facing east, North platform (due north) sits on the left of the dial.
        let snap = RadarSnapshot.make(day: day, fix: at(0, 0.0002), heading: WatchHeading(degrees: 90, accuracy: 5),
                                      rangeIndex: 2, now: now)
        XCTAssertEqual(snap.nearest?.relative ?? 0, -90, accuracy: 0.5)
        XCTAssertLessThan(snap.nearest?.position.x ?? 0, -0.4)
        XCTAssertEqual(snap.north, -90, accuracy: 1e-9)
    }

    func testEveryStateSaysWhatItKnows() {
        let day = WatchFixtureDay.day(now: now)
        func snap(_ d: WatchDay?, _ f: WatchFix?, _ h: WatchHeading? = WatchHeading(degrees: 0, accuracy: 5)) -> RadarSnapshot {
            RadarSnapshot.make(day: d, fix: f, heading: h, rangeIndex: 2, now: now)
        }
        XCTAssertEqual(snap(nil, at(0)).status, .noTrip)
        XCTAssertEqual(snap(day, nil).status, .noPosition)
        XCTAssertEqual(snap(day, at(0, age: 400)).status, .noPosition)
        XCTAssertEqual(snap(day, at(0, age: 400)).notes, ["No fix for 7 min"])
        let stale = snap(day, at(0, age: 50))
        XCTAssertEqual(stale.status, .radar); XCTAssertTrue(stale.dimmed); XCTAssertEqual(stale.notes, ["Fix 50 s old"])
        let north = snap(day, at(0), nil)
        XCTAssertEqual(north.notes, ["North-up"]); XCTAssertEqual(north.north, 0)
        var done = day; done.stops = day.stops.map { var s = $0; s.progress = .done; return s }
        XCTAssertEqual(snap(done, at(0)).status, .allDone(count: day.stops.count))
        let coarse = snap(day, at(0, accuracy: 250))
        XCTAssertEqual(coarse.accuracyFraction, 0.5, accuracy: 1e-9)
    }

    func testOneWristTapPerStopAndNoneForAnythingElse() {
        let (m, source, haptics) = model(day: WatchFixtureDay.day(now: now))
        m.appear()
        XCTAssertEqual(source.started, 2, "fixes and compass")
        source.onFix?(at(0))                      // 230 m from North platform: nothing
        XCTAssertEqual(haptics.taps, 0)
        source.onFix?(at(0.0021 - 0.00054))      // 60 m: one tap
        XCTAssertEqual(haptics.taps, 1)
        XCTAssertEqual(m.alerted, ["fixture:1"])
        source.onFix?(at(0.0021 - 0.0003))       // closer still: no second tap
        source.onFix?(at(0)); source.onFix?(at(0.0021))
        XCTAssertEqual(haptics.taps, 1)
        source.onFix?(at(0.0021, age: 20))       // an old fix never taps
        XCTAssertEqual(haptics.taps, 1)
        // Nothing on the watch changes a stop's progress.
        XCTAssertEqual(m.day?.stop("fixture:1")?.progress, .pending)
    }

    func testANewDayFromThePhoneReArmsAStopSetBackToGo() {
        var day = WatchFixtureDay.day(now: now)
        let (m, source, haptics) = model(day: day)
        source.onFix?(at(0.0021))
        XCTAssertEqual(haptics.taps, 1)
        day.stops[0].progress = .done; m.receive(.success(day))
        XCTAssertTrue(m.alerted.isEmpty)
        source.onFix?(at(0.0021))
        XCTAssertEqual(haptics.taps, 1, "a Done stop does not tap")
        day.stops[0].progress = .pending; m.receive(.success(day))
        source.onFix?(at(0.0021))
        XCTAssertEqual(haptics.taps, 2, "set back to To go on the phone: may tap again")
        m.receive(.failure(.newerVersion(2)))
        XCTAssertNotNil(m.receiveProblem)
        XCTAssertEqual(m.day, day, "an unreadable send keeps the day the watch has")
    }

    func testTheStoreKeepsTheDayAndTheAlertsAcrossALaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WatchDayStore(directory: dir)
        let (m, source, _) = model(day: nil, store: store)
        m.receive(.success(WatchFixtureDay.day(now: now)))
        source.onFix?(at(0.0021))
        let (again, _, _) = model(day: nil, store: store)
        XCTAssertEqual(again.day, WatchFixtureDay.day(now: now))
        XCTAssertEqual(again.alerted, ["fixture:1"])
    }

    func testTheCrownStepsThroughTheRanges() {
        let (m, _, _) = model(day: nil)
        m.crown(0.4); XCTAssertEqual(m.rangeIndex, 0)
        m.crown(4.6); XCTAssertEqual(m.rangeIndex, 5)
        m.crown(12); XCTAssertEqual(m.rangeIndex, 5)
        XCTAssertEqual(m.snapshot.range, 5000)
    }
}

private extension WatchDay {
    func stop(_ id: String) -> WatchStop? { stops.first { $0.id == id } }
}
