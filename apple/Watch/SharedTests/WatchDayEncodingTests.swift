// Run on both sides: in the watch tests and in the phone host's tests, so the encoding is
// checked as built for each.
import XCTest
#if os(watchOS)
@testable import WanderWatch
#else
@testable import WanderWatchHost
#endif

final class WatchDayEncodingTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func input(_ id: String, notes: String = "", progress: String = "To go", label: Bool = false,
                       points: [WatchPoint] = [WatchPoint(latitude: -27.1, longitude: -109.4)]) -> PhoneStopInput {
        PhoneStopInput(id: id, order: 1, name: "Stop \(id)", points: points, notes: notes, progress: progress,
                       isReference: label)
    }

    func testRoundTripThroughTheApplicationContext() throws {
        let day = WatchFixtureDay.day(now: now)
        let context = try day.context()
        XCTAssertEqual(Array(context.keys), [WatchDay.contextKey])
        XCTAssertTrue(context[WatchDay.contextKey] is Data, "a property-list value WCSession accepts")
        XCTAssertTrue(PropertyListSerialization.propertyList(context, isValidFor: .binary))
        let back = try WatchDay(context: context)
        XCTAssertEqual(back, day)
        XCTAssertEqual(back.stops.map(\.progress), day.stops.map(\.progress))
    }

    func testMakeDropsLabelsAndPointlessStopsAndKeepsTheOwnersProgress() {
        let day = WatchDay.make(day: "2027-01-02", title: "t", alertRadius: 50, stops: [
            input("a"), input("b", progress: "Done"), input("c", progress: "Later"),
            input("label", label: true), input("empty", points: []), input("odd", progress: "Visited?"),
        ], now: now)
        XCTAssertEqual(day.stops.map(\.id), ["a", "b", "c", "odd"])
        XCTAssertEqual(day.stops.map(\.progress), [.pending, .done, .later, .pending])
        XCTAssertEqual(day.alertRadius, 50)
    }

    func testNotesCrossAsTheirFirstLines() {
        XCTAssertEqual(WatchDay.firstLines(of: "one\n\n  two  \nthree\nfour"), "one\ntwo\nthree")
        let long = String(repeating: "word ", count: 100)
        let cut = WatchDay.firstLines(of: long)
        XCTAssertLessThanOrEqual(cut.count, WatchDay.notesLimit + 1)
        XCTAssertTrue(cut.hasSuffix("word…"))
    }

    func testAReaderRefusesWhatItCannotRead() throws {
        XCTAssertThrowsError(try WatchDay(context: [:])) { XCTAssertEqual($0 as? WatchDayError, .missing) }
        XCTAssertThrowsError(try WatchDay(context: [WatchDay.contextKey: Data("{}".utf8)])) {
            XCTAssertEqual($0 as? WatchDayError, .unreadable)
        }
        var newer = WatchFixtureDay.day(now: now); newer.version = WatchDay.currentVersion + 1
        XCTAssertThrowsError(try WatchDay(context: try newer.context())) {
            XCTAssertEqual($0 as? WatchDayError, .newerVersion(WatchDay.currentVersion + 1))
        }
        // An older reader of the same version ignores keys it does not know.
        var json = try JSONSerialization.jsonObject(with: WatchFixtureDay.day(now: now).json()) as! [String: Any]
        json["somethingNew"] = 1
        let data = try JSONSerialization.data(withJSONObject: json)
        XCTAssertEqual(try WatchDay(json: data), WatchFixtureDay.day(now: now))
    }

    func testNothingInTheDaySaysVisitedOrCarriesAPosition() throws {
        let text = String(decoding: try WatchFixtureDay.day(now: now).json(), as: UTF8.self).lowercased()
        XCTAssertFalse(text.contains("visit"))
        XCTAssertFalse(text.contains("accuracy"))
        XCTAssertFalse(text.contains("heading"))
    }
}
