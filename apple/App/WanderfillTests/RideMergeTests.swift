import CoreLocation
import UserNotifications
import XCTest
@testable import Wanderfill

// Made-up stops near -27.1, -109.4, about a kilometre apart. No real itinerary.

/// One placemark: an optional NomadMania series line, the stop number, and any extra lines.
private func mark(_ name: String, id: Int? = nil, lon: Double, lat: Double = -27.1,
                  stop: Int?, extra: [String] = [], style: String? = nil) -> String {
    var lines: [String] = []
    if let id { lines.append("Test (серия 68), id \(id)") }
    if let stop { lines.append("остановка \(stop) из 9") }
    lines += extra
    let styleURL = style.map { "<styleUrl>#\($0)</styleUrl>" } ?? ""
    return "<Placemark><name>\(name)</name><description>\(lines.joined(separator: "\n"))</description>\(styleURL)"
        + "<Point><coordinates>\(lon),\(lat),0</coordinates></Point></Placemark>"
}
private func kml(_ marks: [String], title: String = "Test trip") -> Data {
    Data("<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document><name>\(title)</name>\(marks.joined(separator: "\n"))</Document></kml>".utf8)
}
private let days = ["2026-01-01", "2026-01-02"]
private func stopID(_ ids: Int...) -> String { ids.map { "nm:68:\($0)" }.sorted().joined(separator: "+") }

final class RidePlanDiffTests: XCTestCase {
    private let five = kml([
        mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 2),
        mark("C", id: 3, lon: -109.42, stop: 3), mark("D", id: 4, lon: -109.43, stop: 4, extra: ["Path from the car park"]),
        mark("E", id: 5, lon: -109.44, stop: 5),
    ])

    func testEachKindOfChangeIsReportedByStableID() throws {
        let old = try RidePlan.parse(five)
        // A moves 2 m (ignored); C moves about 110 m; B is renamed and goes after D;
        // D's notes change; E is gone; F is new. Numbers shift for C and D without a reorder.
        let new = try RidePlan.parse(kml([
            mark("A", id: 1, lon: -109.40, lat: -27.10002, stop: 1),
            mark("C", id: 3, lon: -109.42, lat: -27.101, stop: 2),
            mark("D", id: 4, lon: -109.43, stop: 3, extra: ["Path from the car park. Needs a guide."]),
            mark("B renamed", id: 2, lon: -109.41, stop: 4),
            mark("F", id: 6, lon: -109.45, stop: 5),
        ]))
        var saved = RideSavedState()
        saved.progress[stopID(5)] = .done
        let diff = RidePlanDiff(active: old, saved: saved, incoming: new, tripDays: days, useFileDays: false)
        XCTAssertFalse(diff.isFirst); XCTAssertFalse(diff.identical)
        XCTAssertEqual(diff.added.map(\.id), [stopID(6)])
        XCTAssertEqual(diff.gone.map(\.id), [stopID(5)])
        XCTAssertEqual(diff.gone.first?.state, .kept(.done))
        XCTAssertEqual(diff.unchanged.map(\.id), [stopID(1)])
        let changed = Dictionary(uniqueKeysWithValues: diff.changed.map { ($0.id, $0.changes) })
        XCTAssertEqual(changed[stopID(2)], [.renamed(from: "B"), .reordered(from: 2, to: 4)])
        XCTAssertEqual(changed[stopID(4)], [.notes])
        guard case .moved(let metres)? = changed[stopID(3)]?.first else { return XCTFail("C did not move") }
        XCTAssertEqual(Double(metres), 111, accuracy: 3)
        XCTAssertEqual(changed[stopID(3)]?.count, 1, "a renumbering alone is not a reorder")
        XCTAssertEqual(diff.saved.progress[stopID(5)], .done, "a gone stop's state stays in the file")
    }

    func testIdenticalContentIsRecognisedThroughFormatting() throws {
        let old = try RidePlan.parse(five)
        let reformatted = String(decoding: five, as: UTF8.self).replacingOccurrences(of: "</Placemark>\n", with: "</Placemark>\n\n   ")
        let new = try RidePlan.parse(Data(reformatted.utf8))
        var saved = RideSavedState(); saved.progress[stopID(1)] = .later
        let diff = RidePlanDiff(active: old, saved: saved, incoming: new, tripDays: days, useFileDays: false)
        XCTAssertTrue(diff.identical)
        XCTAssertEqual(diff.unchanged.count, 5)
        XCTAssertTrue(diff.added.isEmpty && diff.changed.isEmpty && diff.gone.isEmpty)
        XCTAssertEqual(diff.saved.progress, saved.progress)
        let other = try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1)]))
        XCTAssertFalse(RidePlanDiff(active: old, saved: saved, incoming: other, tripDays: days, useFileDays: false).identical)
    }

    func testSplitKeepsDoneDayAndAlertsInBothHalvesAndKeepsTheOldEntry() throws {
        let old = try RidePlan.parse(kml([
            mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.40, stop: 1),
            mark("C", id: 3, lon: -109.42, stop: 2),
        ]))
        let pair = stopID(1, 2)
        XCTAssertEqual(old.stops.first?.id, pair)
        var saved = RideSavedState()
        saved.progress[pair] = .done; saved.notified = [pair]; saved.days[pair] = days[1]
        let new = try RidePlan.parse(kml([
            mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.40, stop: 2),
            mark("C", id: 3, lon: -109.42, stop: 3),
        ]))
        let diff = RidePlanDiff(active: old, saved: saved, incoming: new, tripDays: days, useFileDays: false)
        for half in [stopID(1), stopID(2)] {
            let entry = try XCTUnwrap(diff.changed.first { $0.id == half })
            XCTAssertEqual(entry.state, .carried(.done))
            XCTAssertEqual(entry.day, 1); XCTAssertEqual(entry.daySource, .owner)
            XCTAssertEqual(diff.regrouped[half], [pair])
            XCTAssertEqual(diff.saved.progress[half], .done)
            XCTAssertTrue(diff.saved.notified.contains(half))
            XCTAssertEqual(diff.saved.days[half], days[1])
        }
        XCTAssertTrue(diff.gone.isEmpty, "a stop whose places all went elsewhere is regrouped, not gone")
        XCTAssertEqual(diff.saved.progress[pair], .done, "the old grouping's entry is kept for a later file")
    }

    func testMergeOfDifferentStatesOrWithANewPlaceResetsToGo() throws {
        let old = try RidePlan.parse(kml([
            mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 2),
            mark("C", id: 3, lon: -109.42, stop: 3), mark("D", id: 4, lon: -109.43, stop: 4),
            mark("E", id: 5, lon: -109.44, stop: 5),
        ]))
        var saved = RideSavedState()
        saved.progress[stopID(1)] = .done; saved.notified = [stopID(1), stopID(2), stopID(4), stopID(5)]
        saved.progress[stopID(3)] = .done; saved.progress[stopID(4)] = .done
        saved.progress[stopID(5)] = .later
        saved.days[stopID(4)] = days[1]; saved.days[stopID(5)] = days[1]
        let new = try RidePlan.parse(kml([
            // Done + To go merged; Done with a new place; two Done stops merged; Later alone renamed.
            mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.40, stop: 1),
            mark("C", id: 3, lon: -109.42, stop: 2), mark("New", id: 9, lon: -109.42, stop: 2),
            mark("D", id: 4, lon: -109.43, stop: 3), mark("E", id: 5, lon: -109.43, stop: 3),
        ]))
        let diff = RidePlanDiff(active: old, saved: saved, incoming: new, tripDays: days, useFileDays: false)
        let ab = try XCTUnwrap(diff.changed.first { $0.id == stopID(1, 2) })
        XCTAssertEqual(ab.state, .reset(was: [.done, .pending]))
        XCTAssertEqual(diff.saved.progress[stopID(1, 2)], .pending)
        XCTAssertTrue(diff.saved.notified.contains(stopID(1, 2)), "both parts had alerted")
        let withNew = try XCTUnwrap(diff.changed.first { $0.id == stopID(3, 9) })
        XCTAssertEqual(withNew.state, .reset(was: [.done]))
        XCTAssertEqual(withNew.changes.first, .regrouped(from: ["C"], left: [], joined: ["New"]))
        XCTAssertFalse(diff.saved.notified.contains(stopID(3, 9)))
        let de = try XCTUnwrap(diff.changed.first { $0.id == stopID(4, 5) })
        XCTAssertEqual(de.state, .reset(was: [.done, .later]), "Done and Later disagree")
        XCTAssertEqual(de.day, 1, "both were the owner's day two")
        XCTAssertEqual(diff.saved.days[stopID(4, 5)], days[1])
        // Every source entry is still there.
        for id in [stopID(1), stopID(3), stopID(4), stopID(5)] { XCTAssertNotNil(diff.saved.progress[id]) }
    }

    func testMergeOfTwoDoneStopsIsDoneAndDisagreeingDaysFallBack() throws {
        let old = try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 2)]))
        var saved = RideSavedState()
        saved.progress[stopID(1)] = .done; saved.progress[stopID(2)] = .done
        saved.days[stopID(1)] = days[1]; saved.days[stopID(2)] = days[0]
        let new = try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 1)]))
        let diff = RidePlanDiff(active: old, saved: saved, incoming: new, tripDays: days, useFileDays: false)
        let merged = try XCTUnwrap(diff.changed.first)
        XCTAssertEqual(merged.state, .carried(.done))
        XCTAssertEqual(merged.daySource, .first)
        XCTAssertNil(diff.saved.days[stopID(1, 2)])
    }

    func testGoneStopComesBackWithItsStateFromALaterFile() throws {
        let two = kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 2)])
        let one = kml([mark("B", id: 2, lon: -109.41, stop: 1)])
        var saved = RideSavedState(); saved.progress[stopID(1)] = .done
        let first = RidePlanDiff(active: try RidePlan.parse(two), saved: saved, incoming: try RidePlan.parse(one),
                                 tripDays: days, useFileDays: false)
        XCTAssertEqual(first.gone.map(\.state), [.kept(.done)])
        let back = RidePlanDiff(active: try RidePlan.parse(one), saved: first.saved, incoming: try RidePlan.parse(two),
                                tripDays: days, useFileDays: false)
        XCTAssertEqual(back.added.map(\.state), [.restored(.done)])
        XCTAssertEqual(back.saved.progress[stopID(1)], .done)
    }

    func testFirstImportTouchesNothingSaved() throws {
        var saved = RideSavedState(); saved.progress["x"] = .done
        let diff = RidePlanDiff(active: nil, saved: saved, incoming: try RidePlan.parse(five), tripDays: days, useFileDays: false)
        XCTAssertTrue(diff.isFirst)
        XCTAssertEqual(diff.added.count, 5)
        XCTAssertEqual(diff.saved.progress, saved.progress)
    }

    func testPlaceIDMarkerKeepsAHashedPlaceAcrossARename() throws {
        let plain = try RidePlan.parse(kml([mark("Viewpoint", lon: -109.40, stop: 1)]))
        let id = try XCTUnwrap(plain.places.first?.id)
        XCTAssertTrue(id.hasPrefix("kml:"))
        let renamed = try RidePlan.parse(kml([mark("Viewpoint, north side", lon: -109.40, stop: 1, extra: ["place id: \(id)"])]))
        XCTAssertEqual(renamed.places.first?.id, id)
        var saved = RideSavedState(); saved.progress[id] = .done
        let diff = RidePlanDiff(active: plain, saved: saved, incoming: renamed, tripDays: days, useFileDays: false)
        XCTAssertEqual(diff.changed.first?.state, .kept(.done))
        let russian = try RidePlan.parse(kml([mark("Другое имя", lon: -109.40, stop: 1, extra: ["ID места: \(id)"])]))
        XCTAssertEqual(russian.places.first?.id, id)
        // A malformed id is not an id: the place gets its own hash.
        let bad = try RidePlan.parse(kml([mark("Viewpoint", lon: -109.40, stop: 1, extra: ["place id: kml:xyz"])]))
        XCTAssertNotEqual(bad.places.first?.id, "kml:xyz")
    }
}

final class RideDayMarkerTests: XCTestCase {
    func testBothSpellingsAndTheirTolerances() {
        for text in ["день 2", "День: 2", "day 2", "Day 2 of 2", "DAY:2", "остановка 3 из 18, день 2",
                     "остановка 3 из 18 · day 2", "notes\n  день 2 из 2  \nmore", "день 2\r"] {
            XCTAssertEqual(RideDayMarker.day(in: text).day, 2, text)
            XCTAssertNil(RideDayMarker.day(in: text).problem, text)
        }
        XCTAssertEqual(RideDayMarker.day(in: "day 1").day, 1)
    }
    func testAbsentAndProseAreNotMarkers() {
        for text in ["", "остановка 3 из 18", "open every day 10-18", "Closed on day 2 of the festival",
                     "a day 1 hike", "сегодня день 2", "day two", "holiday 2"] {
            let result = RideDayMarker.day(in: text)
            XCTAssertNil(result.day, text); XCTAssertNil(result.problem, text)
        }
    }
    func testMalformedMarkersAreReportedAndIgnored() throws {
        XCTAssertNil(RideDayMarker.day(in: "день 3").day)
        XCTAssertNotNil(RideDayMarker.day(in: "день 3").problem)
        XCTAssertNil(RideDayMarker.day(in: "day 1\nday 2").day)
        XCTAssertNotNil(RideDayMarker.day(in: "day 1\nday 2").problem)
        XCTAssertEqual(RideDayMarker.day(in: "day 1\nдень 1").day, 1, "the same day twice is still one day")
        let plan = try RidePlan.parse(kml([
            mark("A", id: 1, lon: -109.40, stop: 1, extra: ["день 3"]),
            mark("B", id: 2, lon: -109.41, stop: 2, extra: ["day 1"]), mark("C", id: 3, lon: -109.41, stop: 2, extra: ["day 2"]),
        ]))
        XCTAssertEqual(plan.warnings.count, 2, plan.warnings.joined(separator: "\n"))
        XCTAssertTrue(plan.stops.allSatisfy { $0.fileDay == nil })
    }
    func testAFileWithoutMarkersHasNoFileDays() throws {
        let plan = try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 2)]))
        XCTAssertTrue(plan.places.allSatisfy { $0.day == nil })
        XCTAssertTrue(plan.warnings.isEmpty)
    }
}

@MainActor final class RideReplanModelTests: XCTestCase {
    private var directory: URL!
    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private let original = kml([
        mark("A", id: 1, lon: -109.40, stop: 1, extra: ["день 1"]),
        mark("B", id: 2, lon: -109.41, stop: 2, extra: ["day 2"]),
        mark("C", id: 3, lon: -109.42, stop: 3),
    ])
    private func makeModel(_ data: Data? = nil) async throws -> (RideModel, ReplanSink) {
        let notifications = ProbeNotifications(delivery: ReplanDelivery())
        await notifications.refresh()
        let model = RideModel(directory: directory, manager: ReplanManager(), notifications: notifications)
        let sink = ReplanSink(); model.events = sink
        model.load()
        try model.prepareImport(data ?? original); model.confirmImport()
        return (model, sink)
    }
    private func stop(_ model: RideModel, _ id: Int) throws -> RideStop {
        try XCTUnwrap(model.stops.first { $0.id == stopID(id) })
    }

    func testFileDaysApplyAndAFileWithoutMarkersBehavesAsBefore() async throws {
        let (model, _) = try await makeModel()
        XCTAssertEqual(model.day(for: try stop(model, 1)), model.tripDays[0])
        XCTAssertEqual(model.day(for: try stop(model, 2)), model.tripDays[1])
        XCTAssertEqual(model.day(for: try stop(model, 3)), model.tripDays[0])
        XCTAssertTrue(model.saved.days.isEmpty, "the file's days are not written as the owner's")
        try model.prepareImport(kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 2)]))
        model.confirmImport()
        XCTAssertTrue(model.stops.allSatisfy { model.day(for: $0) == model.tripDays[0] })
    }

    func testOwnersDayWinsUnlessTheyChooseTheFilesDays() async throws {
        let (model, _) = try await makeModel()
        let b = try stop(model, 2)
        model.assign(b, to: model.tripDays[0])
        model.setProgress(.later, for: try stop(model, 1))
        // The agent now puts A on day 2 and keeps B on day 2.
        let revised = kml([
            mark("A", id: 1, lon: -109.40, stop: 1, extra: ["day 2"]),
            mark("B", id: 2, lon: -109.41, stop: 2, extra: ["день 2"]),
            mark("C", id: 3, lon: -109.42, stop: 3),
        ])
        try model.prepareImport(revised)
        var diff = try XCTUnwrap(model.importDiff)
        XCTAssertTrue(diff.fileDaysDiffer)
        let bEntry = try XCTUnwrap(diff.incoming.first { $0.id == b.id })
        XCTAssertEqual(bEntry.daySource, .owner); XCTAssertEqual(bEntry.day, 0); XCTAssertEqual(bEntry.fileDayOverruled, 1)
        let aEntry = try XCTUnwrap(diff.changed.first { $0.id == stopID(1) })
        XCTAssertEqual(aEntry.changes, [.day(from: 0, to: 1)], "markers are not notes")
        model.setUseFileDays(true)
        diff = try XCTUnwrap(model.importDiff)
        XCTAssertEqual(diff.incoming.first { $0.id == b.id }?.day, 1)
        model.setUseFileDays(false)
        model.confirmImport()
        XCTAssertEqual(model.day(for: try stop(model, 2)), model.tripDays[0], "the owner's day stood")
        XCTAssertEqual(model.day(for: try stop(model, 1)), model.tripDays[1], "an unassigned stop follows the file")
        XCTAssertEqual(model.progress(try stop(model, 1)), .pending, "moved to another day: Later becomes To go")
        // Now with the file's days chosen.
        try model.prepareImport(revised); model.setUseFileDays(true); model.confirmImport()
        XCTAssertEqual(model.day(for: try stop(model, 2)), model.tripDays[1])
        XCTAssertNil(model.saved.days[stopID(2)])
    }

    func testRenamedStopKeepsDoneAndTheModelTellsWhatChanged() async throws {
        let (model, sink) = try await makeModel()
        model.setProgress(.done, for: try stop(model, 1))
        model.assign(try stop(model, 3), to: model.tripDays[1])
        try model.prepareImport(kml([
            mark("A, the upper terrace", id: 1, lon: -109.40, stop: 1, extra: ["день 1"]),
            mark("C", id: 3, lon: -109.42, stop: 2), mark("D", id: 4, lon: -109.43, stop: 3),
        ]))
        XCTAssertEqual(model.plan?.stops.count, 3, "nothing changes before Save")
        model.confirmImport()
        XCTAssertEqual(model.progress(try stop(model, 1)), .done)
        XCTAssertEqual(model.day(for: try stop(model, 3)), model.tripDays[1])
        XCTAssertEqual(try stop(model, 1).name, "A, the upper terrace")
        XCTAssertTrue(sink.events.contains { if case .imported = $0 { true } else { false } })
        let replanned = sink.events.compactMap { event -> ([String], [String])? in
            if case .replanned(let added, _, let gone, _) = event { (added, gone) } else { nil }
        }.last
        XCTAssertEqual(replanned?.0, [stopID(4)]); XCTAssertEqual(replanned?.1, [stopID(2)])
        let reopened = RideModel(directory: directory); reopened.load()
        XCTAssertEqual(reopened.progress(try stop(reopened, 1)), .done)
    }

    func testCancelLeavesPlanStateAndFileAsTheyWere() async throws {
        let (model, _) = try await makeModel()
        model.setProgress(.done, for: try stop(model, 1))
        let before = try Data(contentsOf: directory.appendingPathComponent("ride.kml"))
        let state = try Data(contentsOf: directory.appendingPathComponent("ride-state.json"))
        try model.prepareImport(kml([mark("Z", id: 9, lon: -109.49, stop: 1)]))
        model.setUseFileDays(true)
        model.cancelImport()
        XCTAssertNil(model.preview); XCTAssertNil(model.importDiff); XCTAssertFalse(model.useFileDays)
        XCTAssertEqual(model.stops.count, 3)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("ride.kml")), before)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("ride-state.json")), state)
    }

    func testNoImportWhileATripRuns() async throws {
        let (model, _) = try await makeModel()
        model.start()
        XCTAssertTrue(model.running)
        XCTAssertThrowsError(try model.prepareImport(original))
        model.preparePaste(String(decoding: original, as: UTF8.self))
        XCTAssertNil(model.preview); XCTAssertNotNil(model.error)
        XCTAssertTrue(model.running)
    }

    func testPasteOfValidInvalidAndNonKMLText() async throws {
        let (model, _) = try await makeModel()
        model.preparePaste("Here is your plan: hello")
        XCTAssertNil(model.preview); XCTAssertTrue(model.error?.contains("not KML") == true)
        model.error = nil
        model.preparePaste("   ")
        XCTAssertNil(model.preview); XCTAssertNotNil(model.error)
        model.error = nil
        model.preparePaste(nil)
        XCTAssertNil(model.preview); XCTAssertNotNil(model.error)
        model.error = nil
        model.preparePaste("<kml><Document><Placemark>broken")
        XCTAssertNil(model.preview); XCTAssertNotNil(model.error)
        XCTAssertEqual(model.stops.count, 3, "a failed paste leaves the trip")
        model.error = nil
        // An agent's answer often has prose and a code fence around the KML: only the KML is kept.
        let text = String(decoding: kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("Q", id: 7, lon: -109.47, stop: 2)]), as: UTF8.self)
        model.preparePaste("Here is the revised plan:\n```xml\n<?xml version=\"1.0\"?>\n" + text + "\n```\nEnjoy!")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.importDiff?.added.map(\.id), [stopID(7)])
        XCTAssertEqual(model.importDiff?.gone.count, 2)
        model.confirmImport()
        XCTAssertEqual(model.stops.count, 2)
        XCTAssertEqual(String(decoding: try Data(contentsOf: directory.appendingPathComponent("ride.kml")), as: UTF8.self),
                       "<?xml version=\"1.0\"?>\n" + text)
    }

    func testStatusRoundTripsTheMarksAndHoldsOnlyStopPins() async throws {
        let (model, _) = try await makeModel()
        model.setProgress(.done, for: try stop(model, 1))
        model.setProgress(.later, for: try stop(model, 3))
        model.assign(try stop(model, 3), to: model.tripDays[1])
        model.setProgress(.later, for: try stop(model, 3))
        // A fix far from every stop, while a trip runs: it must not appear.
        model.selectDay(model.tripDays[1]); model.start()
        model.locationManager(CLLocationManager(), didUpdateLocations: [CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: -27.3456, longitude: -109.6789), altitude: 0,
            horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date())])
        XCTAssertNotNil(model.fix)
        let text = try XCTUnwrap(model.tripStatus?.text)
        XCTAssertFalse(text.contains("27.3456")); XCTAssertFalse(text.contains("109.6789"))
        for word in ["notified", "radius", "token", "accuracy"] { XCTAssertFalse(text.contains(word), word) }
        let status = try RideTripStatus.parse(text)
        XCTAssertEqual(status.stops.map(\.id), model.stops.map(\.id), "in the imported order")
        for entry in status.stops {
            let stop = try XCTUnwrap(model.stops.first { $0.id == entry.id })
            XCTAssertEqual(RideTripStatus.progress(entry.progress), model.progress(stop))
            XCTAssertEqual(status.days[entry.day - 1], model.day(for: stop))
        }
        // Every number that could be a coordinate belongs to a place of the plan.
        let pins = Set(model.plan!.places.flatMap { [$0.coordinate.latitude, $0.coordinate.longitude] })
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        var numbers: [Double] = []
        func walk(_ value: Any) {
            if let dict = value as? [String: Any] { dict.values.forEach(walk) }
            else if let list = value as? [Any] { list.forEach(walk) }
            else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                let double = number.doubleValue
                if double != double.rounded() { numbers.append(double) }
            }
        }
        walk(object)
        XCTAssertFalse(numbers.isEmpty)
        XCTAssertTrue(numbers.allSatisfy { pins.contains($0) }, "\(numbers)")
        XCTAssertThrowsError(try RideTripStatus.parse(#"{"format":"other","about":"","title":"","days":[],"stops":[]}"#))
        // An agent that keeps the series lines and writes the status's days back gets the same marks.
        model.stop()
    }
}

/// What the preview says is what Save does, and a save interrupted between its two files
/// leaves something each plan reads correctly.
final class RidePlanDiffPromiseTests: XCTestCase {
    /// Every regroup case of `RidePlanDiff`'s rule, plus a gone stop, a day move and a rename.
    private func scenarios() throws -> [(name: String, old: RidePlan, saved: RideSavedState, new: RidePlan, fileDays: Bool)] {
        var all: [(String, RidePlan, RideSavedState, RidePlan, Bool)] = []
        let split = try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.40, stop: 1)]))
        var done = RideSavedState(); done.progress[stopID(1, 2)] = .done; done.notified = [stopID(1, 2)]; done.days[stopID(1, 2)] = days[1]
        all.append(("split", split, done, try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.40, stop: 2)])), false))
        let four = try RidePlan.parse(kml([
            mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 2),
            mark("C", id: 3, lon: -109.42, stop: 3), mark("D", id: 4, lon: -109.43, stop: 4, extra: ["day 1"]),
        ]))
        var marks = RideSavedState()
        marks.progress = [stopID(1): .done, stopID(2): .done, stopID(3): .later, stopID(4): .later]
        marks.notified = [stopID(1), stopID(3)]; marks.days = [stopID(1): days[1], stopID(2): days[1]]
        all.append(("merge of two Done", four, marks, try RidePlan.parse(kml([
            mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 1),
            mark("C", id: 3, lon: -109.42, stop: 2), mark("D", id: 4, lon: -109.43, stop: 3, extra: ["day 2"]),
        ])), false))
        all.append(("merge of Done and Later, a new place, a gone stop", four, marks, try RidePlan.parse(kml([
            mark("A", id: 1, lon: -109.40, stop: 1), mark("C", id: 3, lon: -109.40, stop: 1),
            mark("B", id: 2, lon: -109.41, stop: 2), mark("New", id: 9, lon: -109.41, stop: 2),
        ])), false))
        all.append(("rename and the file's days over the owner's", four, marks, try RidePlan.parse(kml([
            mark("A renamed", id: 1, lon: -109.40, stop: 1, extra: ["day 1"]), mark("B", id: 2, lon: -109.41, stop: 2),
            mark("C", id: 3, lon: -109.42, stop: 3, extra: ["day 2"]), mark("D", id: 4, lon: -109.43, stop: 4, extra: ["day 1"]),
        ])), true))
        return all
    }

    func testInterimStateReadsAsBeforeWithTheOldPlanAndCarriesRegroupedStopsWithTheNew() throws {
        for (name, old, saved, new, fileDays) in try scenarios() {
            let diff = RidePlanDiff(active: old, saved: saved, incoming: new, tripDays: days, useFileDays: fileDays)
            for stop in old.stops {
                XCTAssertEqual(diff.interim.progress[stop.id], saved.progress[stop.id], "\(name): \(stop.name)")
                XCTAssertEqual(diff.interim.days[stop.id], saved.days[stop.id], "\(name): \(stop.name)")
                XCTAssertEqual(diff.interim.notified.contains(stop.id), saved.notified.contains(stop.id), "\(name): \(stop.name)")
            }
            let oldIDs = Set(old.stops.map(\.id))
            for stop in new.stops where !oldIDs.contains(stop.id) {
                XCTAssertEqual(diff.interim.progress[stop.id], diff.saved.progress[stop.id], "\(name): \(stop.name)")
                XCTAssertEqual(diff.interim.days[stop.id], diff.saved.days[stop.id], "\(name): \(stop.name)")
                XCTAssertEqual(diff.interim.notified.contains(stop.id), diff.saved.notified.contains(stop.id), "\(name): \(stop.name)")
            }
        }
    }

    func testEveryRowSaysTheProgressAndDaySaveLeaves() throws {
        for (name, old, saved, new, fileDays) in try scenarios() {
            let diff = RidePlanDiff(active: old, saved: saved, incoming: new, tripDays: days, useFileDays: fileDays)
            for entry in diff.incoming {
                let stop = try XCTUnwrap(new.stops.first { $0.id == entry.id })
                XCTAssertEqual(entry.state.progress, diff.saved.progress[entry.id] ?? .pending, "\(name): \(entry.name)")
                let effective = diff.saved.days[entry.id].flatMap { days.firstIndex(of: $0) } ?? stop.fileDay.map { $0 - 1 } ?? 0
                XCTAssertEqual(entry.day, effective, "\(name): \(entry.name)")
            }
        }
    }

    func testLaterMovedToAnotherDayIsShownAsToGo() throws {
        let old = try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1, extra: ["day 1"])]))
        var saved = RideSavedState(); saved.progress[stopID(1)] = .later; saved.notified = [stopID(1)]
        let new = try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1, extra: ["day 2"])]))
        let diff = RidePlanDiff(active: old, saved: saved, incoming: new, tripDays: days, useFileDays: false)
        let entry = try XCTUnwrap(diff.changed.first)
        XCTAssertEqual(entry.changes, [.day(from: 0, to: 1)])
        XCTAssertEqual(entry.state, .laterMoved)
        XCTAssertEqual(diff.saved.progress[stopID(1)], .pending)
        XCTAssertFalse(diff.saved.notified.contains(stopID(1)))
    }

    func testTheSamePlanWithTheFilesDaysIsNotANoChange() throws {
        let plan = try RidePlan.parse(kml([mark("A", id: 1, lon: -109.40, stop: 1, extra: ["day 2"]),
                                           mark("B", id: 2, lon: -109.41, stop: 2, extra: ["day 1"])]))
        var saved = RideSavedState(); saved.days[stopID(1)] = days[0]; saved.progress[stopID(1)] = .later
        let kept = RidePlanDiff(active: plan, saved: saved, incoming: plan, tripDays: days, useFileDays: false)
        XCTAssertTrue(kept.identical); XCTAssertTrue(kept.changesNothing)
        let fileDays = RidePlanDiff(active: plan, saved: saved, incoming: plan, tripDays: days, useFileDays: true)
        XCTAssertTrue(fileDays.identical)
        XCTAssertFalse(fileDays.changesNothing, "the owner's day and Later change")
        XCTAssertEqual(fileDays.changed.map(\.id), [stopID(1)])
        XCTAssertEqual(fileDays.changed.first?.state, .laterMoved)
        // The file's day equal to the owner's: nothing to change, so nothing is dropped.
        var same = RideSavedState(); same.days[stopID(2)] = days[0]
        XCTAssertTrue(RidePlanDiff(active: plan, saved: same, incoming: plan, tripDays: days, useFileDays: true).changesNothing)
    }
}

/// A save that fails or dies between its writes.
@MainActor final class RideReplanSaveTests: XCTestCase {
    private var root: URL!
    private var directory: URL { root.appendingPathComponent("trip") }
    private var snapshot: URL { root.appendingPathComponent("at-death") }
    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try? FileManager.default.removeItem(at: root)
    }
    private struct Died: Error {}

    private let splitBefore = kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.40, stop: 1),
                                   mark("C", id: 3, lon: -109.42, stop: 2)])
    private let splitAfter = kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.40, stop: 2),
                                  mark("C", id: 3, lon: -109.42, stop: 3)])
    private let mergeBefore = kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 2),
                                   mark("C", id: 3, lon: -109.42, stop: 3)])
    private let mergeAfter = kml([mark("A", id: 1, lon: -109.40, stop: 1), mark("B", id: 2, lon: -109.41, stop: 1),
                                  mark("C", id: 3, lon: -109.42, stop: 2)])

    /// A trip from `before` with every stop of `done` marked Done, and a sink.
    private func makeTrip(_ before: Data, done: [String]) throws -> (RideModel, ReplanSink) {
        let model = RideModel(directory: directory, manager: ReplanManager())
        let sink = ReplanSink(); model.events = sink
        model.load()
        try model.prepareImport(before); model.confirmImport()
        for id in done { model.setProgress(.done, for: try XCTUnwrap(model.stops.first { $0.id == id })) }
        return (model, sink)
    }
    /// Copies the directory as it is at that moment, then fails the write: a phone that died there.
    private func dieAt(_ model: RideModel, file: String, call: Int) {
        var calls = 0
        model.writeFile = { [directory, snapshot] data, url in
            if url.lastPathComponent == file {
                calls += 1
                if calls == call {
                    try FileManager.default.copyItem(at: directory, to: snapshot)
                    throw Died()
                }
            }
            try data.write(to: url, options: .atomic)
        }
    }
    private func reopened(_ url: URL) -> RideModel {
        let model = RideModel(directory: url, manager: ReplanManager()); model.load(); return model
    }
    private func progress(_ model: RideModel, _ ids: Int...) -> RideProgress? {
        model.stops.first { $0.id == stopID(ids) }.map { model.progress($0) }
    }
    private func stopID(_ ids: [Int]) -> String { ids.map { "nm:68:\($0)" }.sorted().joined(separator: "+") }

    private func assertUnchanged(_ model: RideModel, _ sink: ReplanSink, stops: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(model.error, file: file, line: line)
        XCTAssertNotNil(model.preview, "the preview stays open", file: file, line: line)
        XCTAssertEqual(model.stops.count, stops, file: file, line: line)
        XCTAssertFalse(sink.events.contains { if case .replanned = $0 { true } else { false } }, file: file, line: line)
        XCTAssertEqual(sink.events.filter { if case .imported = $0 { true } else { false } }.count, 1, "only the first import",
                       file: file, line: line)
    }

    func testSplitDyingBeforeTheKMLKeepsTheOldTripAndItsDone() throws {
        let (model, sink) = try makeTrip(splitBefore, done: [stopID([1, 2])])
        try model.prepareImport(splitAfter)
        dieAt(model, file: "ride.kml", call: 1)
        model.confirmImport()
        assertUnchanged(model, sink, stops: 2)
        XCTAssertEqual(progress(model, 1, 2), .done)
        for url in [snapshot, directory] {
            let fresh = reopened(url)
            XCTAssertEqual(fresh.stops.count, 2, url.lastPathComponent)
            XCTAssertEqual(progress(fresh, 1, 2), .done, url.lastPathComponent)
        }
    }

    func testSplitDyingAfterTheKMLGivesBothHalvesDone() throws {
        let (model, sink) = try makeTrip(splitBefore, done: [stopID([1, 2])])
        try model.prepareImport(splitAfter)
        dieAt(model, file: "ride-state.json", call: 2)
        model.confirmImport()
        assertUnchanged(model, sink, stops: 2)
        let died = reopened(snapshot)
        XCTAssertEqual(died.stops.count, 3, "the new KML was written")
        XCTAssertEqual(progress(died, 1), .done); XCTAssertEqual(progress(died, 2), .done)
        let rolledBack = reopened(directory)
        XCTAssertEqual(rolledBack.stops.count, 2, "the save put the old KML back")
        XCTAssertEqual(progress(rolledBack, 1, 2), .done)
    }

    func testMergeDyingAtEitherPointKeepsDone() throws {
        for (file, call, stopsAtDeath) in [("ride.kml", 1, 3), ("ride-state.json", 2, 2)] {
            try? FileManager.default.removeItem(at: root)
            let (model, sink) = try makeTrip(mergeBefore, done: [stopID([1]), stopID([2])])
            try model.prepareImport(mergeAfter)
            dieAt(model, file: file, call: call)
            model.confirmImport()
            assertUnchanged(model, sink, stops: 3)
            let died = reopened(snapshot)
            XCTAssertEqual(died.stops.count, stopsAtDeath, file)
            if stopsAtDeath == 3 {
                XCTAssertEqual(progress(died, 1), .done); XCTAssertEqual(progress(died, 2), .done)
            } else {
                XCTAssertEqual(progress(died, 1, 2), .done, file)
            }
            XCTAssertEqual(reopened(directory).stops.count, 3, file)
            XCTAssertEqual(progress(reopened(directory), 1), .done, file)
        }
    }

    func testAReadOnlyDirectoryRefusesTheSaveAndChangesNothing() throws {
        let (model, sink) = try makeTrip(splitBefore, done: [stopID([1, 2])])
        let kml = try Data(contentsOf: directory.appendingPathComponent("ride.kml"))
        let state = try Data(contentsOf: directory.appendingPathComponent("ride-state.json"))
        try model.prepareImport(splitAfter)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        model.confirmImport()
        assertUnchanged(model, sink, stops: 2)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("ride.kml")), kml)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("ride-state.json")), state)
        // Writable again, the same preview saves.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        model.confirmImport()
        XCTAssertNil(model.error)
        XCTAssertEqual(progress(model, 1), .done); XCTAssertEqual(progress(model, 2), .done)
        XCTAssertTrue(sink.events.contains { if case .replanned = $0 { true } else { false } })
    }

    func testAFailedFinalStateWriteWhoseRollbackFailsAdoptsTheNewPlanAndSaysSo() throws {
        let (model, sink) = try makeTrip(splitBefore, done: [stopID([1, 2])])
        try model.prepareImport(splitAfter)
        var stateWrites = 0, kmlWrites = 0
        model.writeFile = { data, url in
            if url.lastPathComponent == "ride-state.json" { stateWrites += 1; if stateWrites == 2 { throw Died() } }
            if url.lastPathComponent == "ride.kml" { kmlWrites += 1; if kmlWrites == 2 { throw Died() } }
            try data.write(to: url, options: .atomic)
        }
        model.confirmImport()
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.stops.count, 3, "memory matches the KML on disk")
        XCTAssertEqual(progress(model, 1), .done); XCTAssertEqual(progress(model, 2), .done)
        XCTAssertFalse(sink.events.contains { if case .replanned = $0 { true } else { false } })
        XCTAssertEqual(reopened(directory).stops.count, 3)
    }
}

@MainActor private final class ReplanSink: RideEventSink {
    var events: [RideEvent] = []
    func record(_ event: RideEvent, at time: Date) { events.append(event) }
}
@MainActor private final class ReplanDelivery: ProbeNotificationDelivering {
    weak var delegate: (any UNUserNotificationCenterDelegate)?
    func access() async -> ProbeNotificationAccess { .init(status: .authorized, alerts: true, sound: true) }
    func requestAccess() async throws {}
    func add(_ request: UNNotificationRequest) async throws {}
}
private final class ReplanManager: ProbeLocationManaging {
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
