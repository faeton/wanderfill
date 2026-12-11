import XCTest
@testable import Wanderfill

/// The approach arithmetic: bearings, words, the honest floor, the pin's decimals.
final class RideApproachTests: XCTestCase {
    func testBearingToTheFourPointsAndAcrossNorth() {
        XCTAssertEqual(RideApproach.bearing(-27.1, -109.4, -27.0, -109.4), 0, accuracy: 0.01)
        XCTAssertEqual(RideApproach.bearing(-27.1, -109.4, -27.1, -109.3), 90, accuracy: 0.1)
        XCTAssertEqual(RideApproach.bearing(-27.1, -109.4, -27.2, -109.4), 180, accuracy: 0.01)
        XCTAssertEqual(RideApproach.bearing(-27.1, -109.4, -27.1, -109.5), 270, accuracy: 0.1)
        // Just west of north: 359.x, not -0.x.
        let b = RideApproach.bearing(-27.1, -109.4, -27.0, -109.4001)
        XCTAssertGreaterThan(b, 359); XCTAssertLessThan(b, 360)
    }

    func testBearingAcrossTheAntimeridianTakesTheShortWay() {
        XCTAssertEqual(RideApproach.bearing(-16.0, 179.99, -16.0, -179.99), 90, accuracy: 0.1)
        XCTAssertEqual(RideApproach.bearing(-16.0, -179.99, -16.0, 179.99), 270, accuracy: 0.1)
        XCTAssertEqual(RideApproach.distance(-16.0, 179.99, -16.0, -179.99), 2_138, accuracy: 5)
    }

    func testRelativeBearingWrapsAcrossNorth() {
        XCTAssertEqual(RideApproach.relative(bearing: 10, heading: 350), 20, accuracy: 1e-9)
        XCTAssertEqual(RideApproach.relative(bearing: 350, heading: 10), -20, accuracy: 1e-9)
        XCTAssertEqual(RideApproach.relative(bearing: 0, heading: 90), -90, accuracy: 1e-9)
        XCTAssertEqual(RideApproach.relative(bearing: 180, heading: 0), -180, accuracy: 1e-9)
        XCTAssertEqual(RideApproach.relative(bearing: 90, heading: 90), 0, accuracy: 1e-9)
    }

    func testEightWordsCentredOnTheirPoints() {
        let expected = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
        for (i, word) in expected.enumerated() {
            let centre = Double(i) * 45
            XCTAssertEqual(RideApproach.word(centre), word)
            XCTAssertEqual(RideApproach.word(centre + 22.4), word)
            XCTAssertEqual(RideApproach.word(centre - 22.4), word)
        }
        XCTAssertEqual(RideApproach.word(359.9), "north")
        XCTAssertEqual(RideApproach.word(-10), "north")
        XCTAssertEqual(RideApproach.word(22.5), "north-east")
    }

    func testDistanceWithinTheGPSErrorSaysOnlyThat() {
        let close = RideApproach.honestDistance(3, accuracy: 8)
        XCTAssertTrue(close.withinError)
        XCTAssertEqual(close.text, "Within the GPS's ±8 m")
        XCTAssertFalse(close.text.contains("3 m"))
        XCTAssertEqual(RideApproach.honestDistance(7, accuracy: 7.2).text, "Within the GPS's ±8 m")
        XCTAssertEqual(RideApproach.honestDistance(8, accuracy: 7.2).text, "8 m")
        let far = RideApproach.honestDistance(42, accuracy: 8)
        XCTAssertFalse(far.withinError); XCTAssertEqual(far.text, "42 m")
        XCTAssertEqual(RideApproach.distanceText(304), "300 m")
        XCTAssertEqual(RideApproach.distanceText(996), "1.0 km")
        XCTAssertEqual(RideApproach.distanceText(1_240), "1.2 km")
        XCTAssertEqual(RideApproach.distanceText(12_600), "13 km")
    }

    func testReadingInsideTheErrorGivesNoDirectionAndNoArrow() {
        let place = RideCoordinate(latitude: -27.1, longitude: -109.4)
        let inside = RideApproach.reading(fixLatitude: -27.10003, fixLongitude: -109.4, accuracy: 10, age: 2,
                                          place: place, heading: 0)
        XCTAssertTrue(inside.withinError); XCTAssertNil(inside.word); XCTAssertNil(inside.arrow)
        let south = RideApproach.reading(fixLatitude: -27.1027, fixLongitude: -109.4, accuracy: 5, age: 2,
                                         place: place, heading: nil)
        XCTAssertEqual(south.distanceText, "300 m"); XCTAssertEqual(south.word, "north"); XCTAssertNil(south.arrow)
        XCTAssertEqual(south.fixText, "GPS ±5 m · fix 2 s old"); XCTAssertFalse(south.oldFix)
        let facingEast = RideApproach.reading(fixLatitude: -27.1027, fixLongitude: -109.4, accuracy: 5, age: 45,
                                              place: place, heading: 90)
        XCTAssertEqual(facingEast.arrow ?? 0, -90, accuracy: 0.01)
        XCTAssertTrue(facingEast.oldFix)
        XCTAssertEqual(RideApproachSection.turnWords(-90), "90 degrees to the left")
        XCTAssertEqual(RideApproachSection.turnWords(4), "Ahead")
    }

    func testDecimalsAsTheSourceWroteThem() {
        XCTAssertEqual(RideApproach.decimals(-27.123), 3)
        XCTAssertEqual(RideApproach.decimals(-109.4), 1)
        XCTAssertEqual(RideApproach.decimals(-27.1234567), 7)
        XCTAssertEqual(RideApproach.decimals(27.0), 0)
        XCTAssertEqual(RideApproach.decimals(0.00001), 5)
        XCTAssertEqual(RideApproach.decimals(.nan), 0)
        XCTAssertEqual(RideApproach.decimals(latitude: -27.12345, longitude: -109.432), 3)
        XCTAssertEqual(RideApproach.precisionText(decimals: 3), "Given to 3 decimals: good to about a hundred metres at best")
        XCTAssertEqual(RideApproach.precisionText(decimals: 1), "Given to 1 decimal: good to about ten kilometres at best")
        XCTAssertEqual(RideApproach.precisionMetres(decimals: 3), 111.195, accuracy: 0.001)
    }

    func testTargetsMergeOnePinAndPutTheNearestFirst() {
        func place(_ id: String, _ lat: Double, _ style: String = "") -> RidePlace {
            RidePlace(id: id, name: id, notes: "", style: style, coordinate: RideCoordinate(latitude: lat, longitude: -109.4), order: 1)
        }
        let samePin = [place("nm:1:1", -27.1), place("nm:2:2", -27.10001)]
        XCTAssertEqual(RideApproach.targets(samePin, latitude: -27.11, longitude: -109.4).count, 1)
        let apart = [place("nm:1:1", -27.1), place("nm:2:2", -27.12), place("label", -27.115, "label")]
        XCTAssertEqual(RideApproach.targets(apart, latitude: -27.119, longitude: -109.4).map(\.id), ["nm:2:2", "nm:1:1"])
    }

    func testConditionsSkipTheImportsBookkeeping() {
        let notes = "Waterfalls (серия 68), id 101\nостановка 3 из 18\nPark fee at the gate; closed Mondays.\nTrail 2 km.\nBring water."
        XCTAssertEqual(RideApproach.conditions(notes), "Park fee at the gate; closed Mondays.\nTrail 2 km.")
        XCTAssertNil(RideApproach.conditions("Test (серия 68), id 999\nостановка 1 из 1"))
    }
}
