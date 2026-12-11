#if DEBUG
import XCTest
@testable import Wanderfill

final class NearbyProbeGateTests: XCTestCase {
    func testReturnCountsOnceUntilAnotherDeparture() {
        var gate = NearbyProbeGate()
        for (distance, expected) in [(0, 0), (49, 0), (20, 0), (50, 0),
                                     (21, 0), (20, 1), (12, 1), (35, 1),
                                     (19, 1), (51, 1), (20, 2)] {
            gate.update(distance: Double(distance))
            XCTAssertEqual(gate.alerts, expected, "distance \(distance)")
        }
    }

    func testEventsOnlyOnCrossingEachBoundary() {
        var gate = NearbyProbeGate()
        XCTAssertNil(gate.update(distance: 49.99))
        XCTAssertEqual(gate.update(distance: 50), .armed)
        XCTAssertNil(gate.update(distance: 70))
        XCTAssertNil(gate.update(distance: 20.01))
        XCTAssertEqual(gate.update(distance: 20), .arrived(1))
        XCTAssertNil(gate.update(distance: 10))
        XCTAssertNil(gate.update(distance: 49))
        XCTAssertEqual(gate.update(distance: 50), .armed)
        XCTAssertEqual(gate.update(distance: 0), .arrived(2))
    }
}
#endif
