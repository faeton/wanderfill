#if DEBUG
struct NearbyProbeGate {
    enum Event: Equatable {
        case armed
        case arrived(Int)
    }

    static let armDistance = 50.0
    static let arrivalDistance = 20.0
    private(set) var armed = false
    private(set) var alerts = 0

    @discardableResult mutating func update(distance: Double) -> Event? {
        if !armed && distance >= Self.armDistance {
            armed = true
            return .armed
        }
        if armed && distance <= Self.arrivalDistance {
            alerts += 1
            armed = false
            return .arrived(alerts)
        }
        return nil
    }
}
#endif
