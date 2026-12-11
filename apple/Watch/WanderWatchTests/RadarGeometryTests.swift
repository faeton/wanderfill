import XCTest
@testable import WanderWatch

final class RadarGeometryTests: XCTestCase {
    let here = WatchPoint(latitude: -27.1, longitude: -109.4)

    func testBearingsToTheFourPoints() {
        let north = WatchPoint(latitude: -27.09, longitude: -109.4)
        let south = WatchPoint(latitude: -27.11, longitude: -109.4)
        let east = WatchPoint(latitude: -27.1, longitude: -109.39)
        let west = WatchPoint(latitude: -27.1, longitude: -109.41)
        XCTAssertEqual(RadarGeometry.bearing(from: here, to: north), 0, accuracy: 0.01)
        XCTAssertEqual(RadarGeometry.bearing(from: here, to: south), 180, accuracy: 0.01)
        // Along a parallel the initial bearing is a hair off 90/270 at this latitude.
        XCTAssertEqual(RadarGeometry.bearing(from: here, to: east), 90, accuracy: 0.01)
        XCTAssertEqual(RadarGeometry.bearing(from: here, to: west), 270, accuracy: 0.01)
        let ne = WatchPoint(latitude: -27.099, longitude: -109.39888)
        XCTAssertEqual(RadarGeometry.bearing(from: here, to: ne), 45, accuracy: 1.5)
    }

    func testDistanceMatchesTheKnownLengthOfALatitudeStep() {
        // 0.001 degree of latitude is 111.2 m on a sphere of the mean radius.
        let p = WatchPoint(latitude: -27.099, longitude: -109.4)
        XCTAssertEqual(RadarGeometry.distance(here, p), 111.19, accuracy: 0.05)
        XCTAssertEqual(RadarGeometry.distance(here, here), 0)
    }

    func testRelativeBearingWrapsAcrossNorth() {
        // Facing 350, a stop at 10 is 20 degrees to the right, not 340 to the left.
        XCTAssertEqual(RadarGeometry.relative(bearing: 10, heading: 350), 20, accuracy: 1e-9)
        // Facing 10, a stop at 350 is 20 degrees to the left.
        XCTAssertEqual(RadarGeometry.relative(bearing: 350, heading: 10), -20, accuracy: 1e-9)
        XCTAssertEqual(RadarGeometry.relative(bearing: 190, heading: 10), 180, accuracy: 1e-9)
        XCTAssertEqual(RadarGeometry.relative(bearing: 0, heading: 0), 0, accuracy: 1e-9)
        // No heading: north-up, the bearing itself.
        XCTAssertEqual(RadarGeometry.relative(bearing: 270, heading: nil), -90, accuracy: 1e-9)
        XCTAssertEqual(RadarGeometry.normalized(-30), 330, accuracy: 1e-9)
        XCTAssertEqual(RadarGeometry.normalized(720), 0, accuracy: 1e-9)
    }

    func testDialPositionInsideAndBeyondTheRange() {
        let ahead = RadarGeometry.dialPosition(distance: 250, relativeBearing: 0, range: 500)
        XCTAssertEqual(ahead.fraction, 0.5); XCTAssertFalse(ahead.beyond)
        XCTAssertEqual(ahead.x, 0, accuracy: 1e-9); XCTAssertEqual(ahead.y, -0.5, accuracy: 1e-9)
        let right = RadarGeometry.dialPosition(distance: 500, relativeBearing: 90, range: 500)
        XCTAssertEqual(right.x, 1, accuracy: 1e-9); XCTAssertEqual(right.y, 0, accuracy: 1e-9)
        XCTAssertFalse(right.beyond, "on the rim exactly is still inside")
        let behind = RadarGeometry.dialPosition(distance: 4000, relativeBearing: 180, range: 500)
        XCTAssertTrue(behind.beyond); XCTAssertEqual(behind.fraction, 1)
        XCTAssertEqual(behind.y, 1, accuracy: 1e-9)
    }

    func testRangeStepsClampAndRingsSayWhatTheyAre() {
        XCTAssertEqual(RadarGeometry.ranges, [100, 200, 500, 1000, 2000, 5000])
        XCTAssertEqual(RadarGeometry.range(at: -3), 100)
        XCTAssertEqual(RadarGeometry.range(at: 99), 5000)
        XCTAssertEqual(RadarGeometry.range(at: RadarGeometry.defaultRangeIndex), 500)
        XCTAssertEqual(RadarGeometry.rings(for: 100).map(\.label), ["50 m", "100 m"])
        XCTAssertEqual(RadarGeometry.rings(for: 1000).map(\.label), ["500 m", "1 km"])
        XCTAssertEqual(RadarGeometry.rings(for: 5000).map(\.label), ["2.5 km", "5 km"])
    }

    func testDistanceAndDirectionWords() {
        XCTAssertEqual(RadarGeometry.distanceText(42), "40 m")
        XCTAssertEqual(RadarGeometry.distanceText(238), "240 m")
        XCTAssertEqual(RadarGeometry.distanceText(1240), "1.2 km")
        XCTAssertEqual(RadarGeometry.distanceText(2000), "2 km")
        XCTAssertEqual(RadarGeometry.distanceText(12_400), "12 km")
        XCTAssertEqual(RadarGeometry.compassWord(0), "north")
        XCTAssertEqual(RadarGeometry.compassWord(44), "north-east")
        XCTAssertEqual(RadarGeometry.compassWord(359), "north")
        XCTAssertEqual(RadarGeometry.compassWord(200), "south")
        XCTAssertEqual(RadarGeometry.compassWord(300), "north-west")
        XCTAssertEqual(RadarGeometry.relativeWord(5), "ahead")
        XCTAssertEqual(RadarGeometry.relativeWord(-50), "ahead left")
        XCTAssertEqual(RadarGeometry.relativeWord(95), "right")
        XCTAssertEqual(RadarGeometry.relativeWord(170), "behind")
    }
}
