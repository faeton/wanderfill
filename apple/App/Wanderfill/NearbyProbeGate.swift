#if DEBUG
struct NearbyProbeGate {
    private(set) var armed = false
    private(set) var alerts = 0

    mutating func update(distance: Double) {
        if distance >= 100 { armed = true }
        if armed && distance <= 50 {
            alerts += 1
            armed = false
        }
    }
}
#endif
