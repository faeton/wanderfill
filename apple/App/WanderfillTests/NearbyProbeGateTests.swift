#if DEBUG
import XCTest
@testable import Wanderfill

final class NearbyProbeGateTests: XCTestCase {
    func testReturnCountsOnceUntilAnotherDeparture() {
        var gate = NearbyProbeGate()
        for (distance, expected) in [(0, 0), (99, 0), (50, 0), (100, 0),
                                     (51, 0), (50, 1), (12, 1), (65, 1),
                                     (48, 1), (101, 1), (49, 2)] {
            gate.update(distance: Double(distance))
            XCTAssertEqual(gate.alerts, expected, "distance \(distance)")
        }
    }
}
#endif
