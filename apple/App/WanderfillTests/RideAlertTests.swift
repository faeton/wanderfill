#if DEBUG
import Combine
import CoreLocation
import UserNotifications
import XCTest
@testable import Wanderfill

// Made-up stops near the other fixtures' island (-27.1, -109.4); B is about 33 m south of A.
private let alertFixture = Data("""
<kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Alert test</name><Folder>
<Placemark><name>A</name><description>Test (серия 68), id 201
остановка 1 из 3</description><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
<Placemark><name>B</name><description>Test (серия 68), id 202
остановка 2 из 3</description><Point><coordinates>-109.4,-27.1003,0</coordinates></Point></Placemark>
<Placemark><name>Area</name><description>остановка 3 из 3</description><styleUrl>#label</styleUrl>
<Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
</Folder></Document></kml>
""".utf8)

private let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
/// Metres in a degree of latitude there, as Core Location measures it.
private let perDegree = CLLocation(latitude: -27.1, longitude: -109.4)
    .distance(from: CLLocation(latitude: -26.1, longitude: -109.4))
/// A fix `metres` north of (-27.1, -109.4), at `seconds` after `origin`.
private func north(_ metres: Double, at seconds: Double = 0, accuracy: Double = 5) -> CLLocation {
    CLLocation(coordinate: CLLocationCoordinate2D(latitude: -27.1 + metres / perDegree, longitude: -109.4),
               altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5,
               timestamp: origin.addingTimeInterval(seconds))
}

final class RideAlertGateTests: XCTestCase {
    private var stopA: RideStop!
    private var stopB: RideStop!
    private var area: RideStop!
    override func setUpWithError() throws {
        let stops = try RidePlan.parse(alertFixture).stops.sorted { $0.order < $1.order }
        stopA = stops[0]; stopB = stops[1]; area = stops[2]
    }
    private func decide(_ fix: CLLocation, radius: Double = 100, switches: RideAlertSwitches = .init(),
                        notified: Set<String> = [], records: [String: RideAlertRecord] = [:],
                        track: RideAlertTrack = .init(), stops: [RideStop]? = nil,
                        eligible: (RideStop) -> Bool = { _ in true }) -> RideAlertGate.Decision {
        RideAlertGate.decide(stops ?? [stopA], at: fix, radius: radius, switches: switches, notified: notified,
                             records: records, track: track, eligible: eligible)
    }

    func testDistancesForEachRadius() {
        XCTAssertEqual(RideSavedState.radii.map { RideAlertGate.arrivalDistance(radius: $0) }, [20, 20, 100 / 3, 200 / 3, 100, 500 / 3])
        XCTAssertEqual(RideSavedState.radii.map { RideAlertGate.leavingDistance(radius: $0) }, [60, 90, 140, 250, 375, 625])
    }
    func testApproachAtTheRadiusAndNotAfterIt() {
        XCTAssertEqual(decide(north(99)).approach.map(\.id), [stopA.id])
        XCTAssertTrue(decide(north(101)).approach.isEmpty)
        XCTAssertTrue(decide(north(50), notified: [stopA.id]).approach.isEmpty)
    }
    func testArrivalBoundaryAndOnlyAfterAnApproachFromFarther() {
        let sent = [stopA.id: RideAlertRecord(approachDistance: 95)]
        XCTAssertEqual(decide(north(33), notified: [stopA.id], records: sent).arrival.map(\.id), [stopA.id])
        XCTAssertTrue(decide(north(34), notified: [stopA.id], records: sent).arrival.isEmpty)
        // Not before the approach, and not when the approach itself was sent that close.
        XCTAssertTrue(decide(north(10)).arrival.isEmpty)
        let close = [stopA.id: RideAlertRecord(approachDistance: 30)]
        XCTAssertTrue(decide(north(5), notified: [stopA.id], records: close).arrival.isEmpty)
        // An approach sent by an older build, distance unknown, still allows the arrival.
        XCTAssertEqual(decide(north(5), notified: [stopA.id]).arrival.count, 1)
        // At 20 m the arrival distance is the radius: an approach there is always that close.
        let tight = [stopA.id: RideAlertRecord(approachDistance: 19)]
        XCTAssertTrue(decide(north(5), radius: 20, notified: [stopA.id], records: tight).arrival.isEmpty)
        // At 50 m the floor of 20 m holds.
        let fifty = [stopA.id: RideAlertRecord(approachDistance: 45)]
        XCTAssertEqual(decide(north(19), radius: 50, notified: [stopA.id], records: fifty).arrival.count, 1)
        XCTAssertTrue(decide(north(21), radius: 50, notified: [stopA.id], records: fifty).arrival.isEmpty)
    }
    func testOnceOnlyAndSwitchesOff() {
        var record = RideAlertRecord(approachDistance: 90); record.arrival = true
        XCTAssertTrue(decide(north(5), notified: [stopA.id], records: [stopA.id: record]).arrival.isEmpty)
        let off = RideAlertSwitches(arrival: false, leaving: false)
        let sent = [stopA.id: RideAlertRecord(approachDistance: 90)]
        XCTAssertTrue(decide(north(5), switches: off, notified: [stopA.id], records: sent).arrival.isEmpty)
        let near = RideAlertTrack(near: [stopA.id], beyondSince: [stopA.id: origin])
        XCTAssertTrue(decide(north(300, at: 60), switches: off, notified: [stopA.id], records: sent, track: near).leaving.isEmpty)
        record.leaving = true
        XCTAssertTrue(decide(north(300, at: 60), notified: [stopA.id], records: [stopA.id: record], track: near).leaving.isEmpty)
    }

    /// Walks the fixes through the gate as the model does; returns the leaving decisions.
    private func walk(_ fixes: [CLLocation], radius: Double = 100) -> [Bool] {
        var track = RideAlertTrack()
        let sent = [stopA.id: RideAlertRecord(approachDistance: 90)]
        return fixes.map { fix in
            let decision = decide(fix, radius: radius, notified: [stopA.id], records: sent, track: track)
            track = decision.track
            return !decision.leaving.isEmpty
        }
    }
    func testLeavingNeedsTheMarginForTheDwell() {
        // Within, then beyond 140 m from 10 s: due at 30 s, not at 29 s.
        XCTAssertEqual(walk([north(80, at: 0), north(141, at: 10), north(160, at: 29), north(170, at: 30)]),
                       [false, false, false, true])
        // Just inside the leaving distance, however long, is not beyond it.
        XCTAssertEqual(walk([north(80, at: 0), north(139.5, at: 10), north(139.5, at: 40)]), [false, false, false])
    }
    func testJitterAroundTheMarginRestartsTheDwell() {
        // Standing about 130 m away with ±20 m fixes: every dip under 140 m restarts the wait.
        let fixes = (0..<12).map { i in north(i.isMultiple(of: 3) ? 125 : 148, at: Double(i) * 5, accuracy: 20) }
        XCTAssertEqual(walk([north(90, at: -5)] + fixes).filter { $0 }.count, 0)
    }
    func testPassByAndReturnDoesNotLeaveUntilItReallyLeaves() {
        // A road passes the stop, swings 200 m out for 15 s and comes back past it.
        let fixes = [north(90, at: 0), north(200, at: 5), north(210, at: 19), north(120, at: 25),
                     north(60, at: 30), north(150, at: 40), north(300, at: 59), north(320, at: 60)]
        XCTAssertEqual(walk(fixes), [false, false, false, false, false, false, false, true])
    }
    func testLeavingOnlyAfterAFixWithinTheRadiusThisSession() {
        // Notified on an earlier day, started far away: no Leaving about a stop not passed now.
        XCTAssertEqual(walk([north(500, at: 0), north(500, at: 30), north(500, at: 60)]), [false, false, false])
    }
    func testDoneLaterOtherDayAndAreaLabelsStaySilent() {
        let all: [RideStop] = [stopA, stopB, area]
        XCTAssertEqual(decide(north(0), stops: all).approach.map(\.id).sorted(), [stopA.id, stopB.id].sorted())
        XCTAssertEqual(decide(north(0), stops: all) { $0.id != self.stopA.id }.approach.map(\.id), [stopB.id])
        let near = RideAlertTrack(near: [stopA.id], beyondSince: [stopA.id: origin])
        XCTAssertTrue(decide(north(300, at: 60), notified: [stopA.id], track: near) { _ in false }.leaving.isEmpty)
    }
    func testARoughFixProvesAStopNearOnlyWhenItsWholeErrorIsInsideTheRadius() {
        func certain(_ fix: CLLocation, radius: Double = 100, notified: Set<String> = [],
                     stops: [RideStop]? = nil, eligible: (RideStop) -> Bool = { _ in true }) -> [String] {
            RideAlertGate.certainlyWithin(stops ?? [stopA], at: fix, radius: radius, now: origin,
                                          notified: notified, eligible: eligible).map(\.id)
        }
        // 50 m away with a 40 m error is at most 90 m away; with a 60 m error it may be 110 m.
        XCTAssertEqual(certain(north(50, accuracy: 40)), [stopA.id])
        XCTAssertEqual(certain(north(50, accuracy: 60)), [])
        XCTAssertEqual(certain(north(59, accuracy: 40)), [stopA.id])
        XCTAssertEqual(certain(north(61, accuracy: 40)), [])
        // A fix good enough for `usable` is the ordinary rule's business, not this one's.
        XCTAssertEqual(certain(north(50, accuracy: 20)), [])
        XCTAssertEqual(certain(north(50, accuracy: -1)), [])
        // An old fix, a stop already alerted, a stop the caller rules out and an area label.
        XCTAssertEqual(certain(north(50, at: -16, accuracy: 40)), [])
        XCTAssertEqual(certain(north(50, at: -15, accuracy: 40)), [stopA.id])
        XCTAssertEqual(certain(north(50, accuracy: 40), notified: [stopA.id]), [])
        XCTAssertEqual(certain(north(50, accuracy: 40)) { _ in false }, [])
        XCTAssertEqual(certain(north(10, accuracy: 40), stops: [area]), [])
        // No radius is proved by an error as large as itself, and 20 m never is.
        XCTAssertEqual(certain(north(0, accuracy: 25), radius: 20), [])
        XCTAssertEqual(certain(north(0, accuracy: 50), radius: 50), [])
        XCTAssertEqual(certain(north(5, accuracy: 40), radius: 50), [stopA.id])
        XCTAssertEqual(certain(north(200, accuracy: 250), radius: 500), [stopA.id])
        XCTAssertEqual(certain(north(200, accuracy: 251), radius: 500), [])
    }
    func testARoughFixKeepsOrRestartsTheWaitForLeaving() {
        let before = RideAlertTrack(near: [], beyondSince: [stopA.id: origin])
        func after(_ fix: CLLocation, radius: Double = 100) -> RideAlertTrack {
            RideAlertGate.track(before, afterRough: fix, stops: [stopA, area], radius: radius, now: origin)
        }
        // Leaving is beyond 140 m at this radius. 200 m give or take 40 is beyond it for certain.
        XCTAssertEqual(after(north(200, accuracy: 40)), before)
        // 170 m give or take 40 may be 130 m: the wait starts again; the stop is not "near".
        XCTAssertEqual(after(north(170, accuracy: 40)), RideAlertTrack())
        // 40 m give or take 40 is within the radius for certain.
        XCTAssertEqual(after(north(40, accuracy: 40)), RideAlertTrack(near: [stopA.id]))
        // An error too large to prove nearness still restarts the wait, up to the roughest
        // fix that counts; past it a fix says nothing, or a run of them in a pocket would
        // put Leaving off for ever. A usable, a stale and an unmeasured fix are not this
        // rule's and change nothing.
        XCTAssertEqual(after(north(300, accuracy: 250)), RideAlertTrack())
        XCTAssertEqual(after(north(300, accuracy: 400)), before)
        XCTAssertEqual(after(north(40, accuracy: 10)), before)
        XCTAssertEqual(after(north(40, at: -16, accuracy: 40)), before)
        XCTAssertEqual(after(north(40, accuracy: -1)), before)
    }
    func testNearbyStopsShareTheDecisionAndTheMessage() {
        let both = decide(north(-15), stops: [stopA, stopB])
        XCTAssertEqual(both.approach.count, 2)
        XCTAssertEqual(RideAlertGate.message(.approach, for: both.approach, radius: 100).title, "2 trip stops nearby")
        XCTAssertEqual(RideAlertGate.message(.leaving, for: both.approach, radius: 100).title, "Leaving 2 stops — still To go")
        XCTAssertEqual(RideAlertGate.message(.arrival, for: [stopA], radius: 100).title, "At A")
        let leaving = RideAlertGate.message(.leaving, for: [stopA], radius: 100)
        XCTAssertEqual(leaving.title, "Leaving A — still To go")
        XCTAssertTrue(leaving.body.contains("Done") && leaving.body.contains("Later"))
    }
}

@MainActor final class RideAlertModelTests: XCTestCase {
    // XCTest makes an instance for each test: each has a folder and a clock of its own.
    private nonisolated let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var clock = origin
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func makeModel() async throws -> (RideModel, AlertTestDelivery) {
        let delivery = AlertTestDelivery()
        let notifications = ProbeNotifications(delivery: delivery)
        await notifications.refresh()
        let model = RideModel(directory: directory, manager: AlertTestManager(), notifications: notifications,
                              now: { [unowned self] in clock })
        try model.prepareImport(alertFixture); model.confirmImport()
        return (model, delivery)
    }
    /// A fix `metres` north of stop A, `seconds` after the start, with the clock moved there.
    private func walk(_ model: RideModel, _ delivery: AlertTestDelivery, _ metres: Double, at seconds: Double,
                      expect count: Int) async {
        clock = origin.addingTimeInterval(seconds)
        model.locationManager(CLLocationManager(), didUpdateLocations: [north(metres, at: seconds)])
        for _ in 0..<100 where delivery.requests.count < count { await Task.yield() }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(delivery.requests.count, count, "after the fix at \(metres) m")
    }
    private func titles(_ delivery: AlertTestDelivery) -> [String] { delivery.requests.map(\.content.title) }

    func testApproachArrivalLeavingOnceEachThenToGoStartsAgain() async throws {
        let (model, delivery) = try await makeModel()
        let sink = EventSink(); model.events = sink
        let stop = model.stops.first { $0.id.hasSuffix("201") }!
        model.assign(model.stops.first { $0.id.hasSuffix("202") }!, to: model.tripDays[1])
        model.start()
        await walk(model, delivery, 150, at: 0, expect: 0)
        await walk(model, delivery, 90, at: 5, expect: 1)
        await walk(model, delivery, 60, at: 10, expect: 1)
        await walk(model, delivery, 20, at: 15, expect: 2)
        await walk(model, delivery, 5, at: 20, expect: 2)
        await walk(model, delivery, 150, at: 30, expect: 2)
        await walk(model, delivery, 200, at: 50, expect: 3)
        await walk(model, delivery, 400, at: 90, expect: 3)
        await walk(model, delivery, 50, at: 100, expect: 3)
        await walk(model, delivery, 400, at: 140, expect: 3)
        XCTAssertEqual(titles(delivery), ["Nearby: A", "At A", "Leaving A — still To go"])
        XCTAssertEqual(model.saved.notified, [stop.id])
        let record = try XCTUnwrap(model.alerts.records[stop.id])
        XCTAssertEqual(try XCTUnwrap(record.approachDistance), 90, accuracy: 0.5)
        XCTAssertTrue(record.arrival && record.leaving)
        XCTAssertEqual(sink.kinds, ["approach", "arrival", "leaving"])
        // Recorded across a relaunch, beside ride-state.json.
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("ride-alerts.json").path))
        XCTAssertEqual(RideAlerts(directory: directory).records[stop.id]?.leaving, true)
        // To go starts all three again.
        model.setProgress(.pending, for: stop)
        await walk(model, delivery, 80, at: 150, expect: 4)
        await walk(model, delivery, 10, at: 155, expect: 5)
        let again = try XCTUnwrap(model.alerts.records[stop.id])
        XCTAssertEqual(try XCTUnwrap(again.approachDistance), 80, accuracy: 0.5)
        XCTAssertTrue(again.arrival && !again.leaving)
    }
    func testAWalkThroughOnRoughFixesStillGivesTheApproachAndLaterTheLeaving() async throws {
        let (model, delivery) = try await makeModel()
        let stop = model.stops.first { $0.id.hasSuffix("201") }!
        model.assign(model.stops.first { $0.id.hasSuffix("202") }!, to: model.tripDays[1])
        model.start()
        func rough(_ metres: Double, at seconds: Double, expect count: Int) async {
            clock = origin.addingTimeInterval(seconds)
            model.locationManager(CLLocationManager(), didUpdateLocations: [north(metres, at: seconds, accuracy: 40)])
            for _ in 0..<100 where delivery.requests.count < count { await Task.yield() }
            for _ in 0..<5 { await Task.yield() }
            XCTAssertEqual(delivery.requests.count, count, "after the rough fix at \(metres) m")
        }
        await walk(model, delivery, 300, at: 0, expect: 0)
        // 70 m away, give or take 40: perhaps 110 m, so nothing is said yet.
        await rough(70, at: 5, expect: 0)
        XCTAssertNil(model.fix, "a rough fix is never shown as the position")
        // 40 m away, give or take 40: within 100 m whatever the error.
        await rough(40, at: 10, expect: 1)
        await rough(10, at: 15, expect: 1)
        XCTAssertEqual(titles(delivery), ["Nearby: A"])
        XCTAssertEqual(model.saved.notified, [stop.id])
        XCTAssertEqual(model.progress(stop), .pending, "an alert never marks a stop")
        // No arrival from rough fixes. Leaving waits for 20 s beyond, counted from the first
        // good fix out there (the stop was near in between), and a rough fix that may be
        // back inside starts the wait again.
        await walk(model, delivery, 300, at: 30, expect: 1)
        await rough(170, at: 40, expect: 1)
        await walk(model, delivery, 300, at: 52, expect: 1)
        await rough(400, at: 60, expect: 1)
        await walk(model, delivery, 320, at: 73, expect: 2)
        XCTAssertEqual(titles(delivery), ["Nearby: A", "Leaving A — still To go"])
    }
    func testEveryFixOfABatchIsTakenInOrder() async throws {
        let (model, delivery) = try await makeModel()
        model.assign(model.stops.first { $0.id.hasSuffix("202") }!, to: model.tripDays[1])
        model.start()
        clock = origin.addingTimeInterval(10)
        // Handed over together: through the radius and out again; only the last is far.
        model.locationManager(CLLocationManager(), didUpdateLocations: [
            north(300, at: 0), north(60, at: 4), north(300, at: 10),
        ])
        for _ in 0..<100 where delivery.requests.isEmpty { await Task.yield() }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(titles(delivery), ["Nearby: A"])
        XCTAssertEqual(try XCTUnwrap(model.fix).distance(from: north(300)), 0, accuracy: 0.5)
    }
    func testMovingToAnotherDayResetsTheFollowUps() async throws {
        let (model, delivery) = try await makeModel()
        let stop = model.stops.first { $0.id.hasSuffix("201") }!
        model.setProgress(.done, for: model.stops.first { $0.id.hasSuffix("202") }!)
        model.start()
        await walk(model, delivery, 90, at: 0, expect: 1)
        await walk(model, delivery, 10, at: 5, expect: 2)
        model.stop()
        model.assign(stop, to: model.tripDays[1]); model.selectDay(model.tripDays[1]); model.start()
        await walk(model, delivery, 90, at: 20, expect: 3)
        await walk(model, delivery, 10, at: 25, expect: 4)
        XCTAssertEqual(titles(delivery).suffix(2), ["Nearby: A", "At A"])
    }
    func testOptionsPersistAndSilenceTheFollowUps() async throws {
        let (model, delivery) = try await makeModel()
        model.alerts.switches.arrival = false
        model.alerts.switches.leaving = false
        XCTAssertEqual(RideAlerts(directory: directory).switches, RideAlertSwitches(arrival: false, leaving: false))
        model.assign(model.stops.first { $0.id.hasSuffix("202") }!, to: model.tripDays[1])
        model.start()
        await walk(model, delivery, 90, at: 0, expect: 1)
        await walk(model, delivery, 5, at: 5, expect: 1)
        await walk(model, delivery, 400, at: 10, expect: 1)
        await walk(model, delivery, 400, at: 40, expect: 1)
    }
    func testTripAlertsAreTimeSensitiveWithActionsOnlyForOneStop() async throws {
        let (model, delivery) = try await makeModel()
        model.start()
        await walk(model, delivery, -15, at: 0, expect: 1) // A and B are both within 100 m
        let shared = try XCTUnwrap(delivery.requests.first)
        XCTAssertEqual(shared.content.title, "2 trip stops nearby")
        XCTAssertEqual(shared.content.interruptionLevel, .timeSensitive)
        XCTAssertEqual(shared.content.categoryIdentifier, RideNotifications.groupCategory)
        XCTAssertTrue(shared.content.userInfo.isEmpty)
        XCTAssertNil(shared.trigger)
        let single = RideNotifications.request(.leaving, for: [model.stops[0]], radius: 100)
        XCTAssertEqual(single.content.interruptionLevel, .timeSensitive)
        XCTAssertEqual(single.content.categoryIdentifier, RideNotifications.singleCategory)
        XCTAssertEqual(single.content.userInfo as? [String: String], ["stop": model.stops[0].id])
        XCTAssertTrue(single.identifier.hasPrefix(RideNotifications.prefix))
        // The categories: Done and Later for one stop, in the background, no unlock; none for several.
        let categories = Dictionary(uniqueKeysWithValues: RideNotifications.categories.map { ($0.identifier, $0) })
        XCTAssertEqual(categories[RideNotifications.singleCategory]?.actions.map(\.title), ["Done", "Later"])
        XCTAssertEqual(categories[RideNotifications.singleCategory]?.actions.map(\.options), [[], []])
        XCTAssertEqual(categories[RideNotifications.groupCategory]?.actions.count, 0)
        XCTAssertEqual(delivery.categories.map(\.identifier).sorted(), ["ride.stop", "ride.stops"])
        // The probe's and the test's notifications stay as they were.
        await model.notifications.sendTest()
        XCTAssertEqual(delivery.requests.last?.content.interruptionLevel, .active)
        XCTAssertNotNil(RideNotifications.presentation(for: shared.identifier))
        XCTAssertNil(RideNotifications.presentation(for: "nearby-probe-1"))
    }
    func testFailedDeliveryRecordsNoStage() async throws {
        let (model, delivery) = try await makeModel()
        model.assign(model.stops.first { $0.id.hasSuffix("202") }!, to: model.tripDays[1])
        model.start()
        await walk(model, delivery, 90, at: 0, expect: 1)
        delivery.fail = true
        await walk(model, delivery, 10, at: 5, expect: 2)
        let id = model.stops.first { $0.id.hasSuffix("201") }!.id
        XCTAssertEqual(model.alerts.records[id]?.arrival, false)
        delivery.fail = false
        await walk(model, delivery, 8, at: 6, expect: 3) // tried again at the next fix
        XCTAssertEqual(model.alerts.records[id]?.arrival, true)
        delivery.fail = true
        model.setProgress(.pending, for: model.stops.first { $0.id == id }!)
        await walk(model, delivery, 90, at: 10, expect: 4)
        XCTAssertFalse(model.saved.notified.contains(id))
    }

    func testDoneAndLaterFromAnAlertGoThroughSetProgress() async throws {
        let (model, _) = try await makeModel()
        let sink = EventSink(); model.events = sink
        let a = model.stops.first { $0.id.hasSuffix("201") }!, b = model.stops.first { $0.id.hasSuffix("202") }!
        model.answer(try XCTUnwrap(RideNotificationReply(identifier: "ride-alert-leaving-1", action: "ride.done",
                                                         userInfo: ["stop": a.id])))
        model.answer(try XCTUnwrap(RideNotificationReply(identifier: "ride-alert-approach-2", action: "ride.later",
                                                         userInfo: ["stop": b.id])))
        XCTAssertEqual(model.progress(a), .done)
        XCTAssertEqual(model.progress(b), .later)
        XCTAssertEqual(sink.answers, ["\(a.id):Done", "\(b.id):Later"])
        XCTAssertEqual(sink.progress, ["\(a.id):Done", "\(b.id):Later"])
        let reopened = RideModel(directory: directory); reopened.load()
        XCTAssertEqual(reopened.progress(a), .done)
        XCTAssertEqual(reopened.progress(b), .later)
    }
    func testAnswersThatChangeNothing() async throws {
        let (model, _) = try await makeModel()
        let sink = EventSink(); model.events = sink
        // A stop no longer in the plan, an area label, a shared alert, a dismissal, a probe alert.
        model.answer(RideNotificationReply(action: .done, stop: "nm:68:999"))
        model.answer(RideNotificationReply(action: .done, stop: model.stops.first(where: \.isReference)!.id))
        model.answer(RideNotificationReply(action: .later, stop: nil))
        XCTAssertNil(RideNotificationReply(identifier: "ride-alert-approach-1", action: UNNotificationDismissActionIdentifier, userInfo: [:]))
        XCTAssertNil(RideNotificationReply(identifier: "nearby-probe-1", action: "ride.done", userInfo: ["stop": model.stops[0].id]))
        XCTAssertTrue(model.saved.progress.isEmpty)
        XCTAssertTrue(sink.answers.isEmpty)
        // Opening a shared alert brings Trips forward and opens no stop; a single one opens its stop.
        var opened = 0
        let watch = model.alerts.opened.sink { opened += 1 }
        model.answer(try XCTUnwrap(RideNotificationReply(identifier: "ride-alert-approach-1",
                                                         action: UNNotificationDefaultActionIdentifier, userInfo: [:])))
        XCTAssertFalse(model.detailShown)
        let a = model.stops.first { $0.id.hasSuffix("201") }!
        model.answer(RideNotificationReply(action: .open, stop: a.id))
        XCTAssertEqual(opened, 2)
        XCTAssertTrue(model.detailShown)
        XCTAssertEqual(model.selectedID, a.id)
        XCTAssertEqual(model.progress(a), .pending)
        watch.cancel()
    }
    func testTheDelegateHandsAnswersToTheModel() async throws {
        let (model, delivery) = try await makeModel()
        let a = model.stops.first { $0.id.hasSuffix("201") }!
        XCTAssertTrue(delivery.delegate === model.notifications)
        model.notifications.responder?("ride-alert-arrival-1", "ride.later", ["stop": a.id])
        XCTAssertEqual(model.progress(a), .later)
    }
}

@MainActor private final class EventSink: RideEventSink {
    var kinds: [String] = []
    var answers: [String] = []
    var progress: [String] = []
    func record(_ event: RideEvent, at time: Date) {
        switch event {
        case .alertSent: kinds.append("approach")
        case .followUpSent(let kind, _, _, _): kinds.append(kind.rawValue)
        case .alertAnswered(let stop, let to): answers.append("\(stop):\(to.rawValue)")
        case .progressChanged(let stop, let to, _, _): progress.append("\(stop):\(to.rawValue)")
        default: break
        }
    }
}

@MainActor private final class AlertTestDelivery: ProbeNotificationDelivering {
    weak var delegate: (any UNUserNotificationCenterDelegate)?
    var requests: [UNNotificationRequest] = []
    var categories: Set<UNNotificationCategory> = []
    var fail = false
    func access() async -> ProbeNotificationAccess {
        .init(status: .authorized, alerts: true, sound: true, timeSensitive: .enabled)
    }
    func requestAccess() async throws {}
    func add(_ request: UNNotificationRequest) async throws {
        requests.append(request)
        if fail { throw RideImportError("Delivery failed") }
    }
    func setCategories(_ categories: Set<UNNotificationCategory>) { self.categories = categories }
}
private final class AlertTestManager: ProbeLocationManaging {
    weak var delegate: (any CLLocationManagerDelegate)?
    var desiredAccuracy: CLLocationAccuracy = 0
    var allowsBackgroundLocationUpdates = false
    var showsBackgroundLocationIndicator = false
    var pausesLocationUpdatesAutomatically = true
    var activityType: CLActivityType = .other
    var authorizationStatus: CLAuthorizationStatus = .authorizedWhenInUse
    func requestWhenInUseAuthorization() {}
    func startUpdatingLocation() {}
    func stopUpdatingLocation() {}
}
#endif
