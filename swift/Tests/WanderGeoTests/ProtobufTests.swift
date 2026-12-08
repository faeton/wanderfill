import Testing
@testable import WanderGeo

/// The geometry commands of the specification's own example: MoveTo(3, 6), LineTo(8, 12),
/// LineTo(20, 34), ClosePath is `[9 3 6 18 5 6 12 22 15]` (vector_tile.proto).
@Test func theSpecificationsExampleDecodes() throws {
    let ring = try MVT.geometry([9, 6, 12, 18, 10, 12, 24, 44, 15], .polygon, extent: 4096)
    #expect(ring == .polygon([[[3, 4090], [8, 4084], [20, 4062], [3, 4090]]]),
            "y counts up from the south edge, and the ring is closed")
    #expect(MVT.zigzag(0) == 0 && MVT.zigzag(1) == -1 && MVT.zigzag(2) == 1 && MVT.zigzag(3) == -2)
}

@Test func whatIsNotATileIsNotAnEmptyOne() {
    #expect(MVT.parse([]) == MVTTile(layers: []), "no bytes: an absent tile")
    #expect(MVT.parse(Array("<html>log in to the wifi</html>".utf8)) == nil)
    #expect(MVT.parse(Array("error".utf8)) == nil, "it decodes, to no layer at all")
}

/// `neighbourhood` is a set in Python, and the resolver walks it and stops early. These
/// are the orders CPython 3.13 gives (`tests/`: `list(neighbourhood(lat, lon, z, ring))`),
/// negative tiles beside the antimeridian and a ring of two included.
struct SetOrderCase: Sendable {
    let x: Int, y: Int, ring: Int
    let order: [[Int]]
}

let setOrderCases: [SetOrderCase] = [
    SetOrderCase(x: 569, y: 483, ring: 1, order: [[569, 484], [568, 482], [569, 483], [570, 482], [569, 482], [568, 484],
                   [570, 484], [568, 483], [570, 483]]),
    SetOrderCase(x: 142, y: 120, ring: 1, order: [[142, 119], [141, 120], [143, 120], [141, 119], [143, 119], [142, 121],
                   [141, 121], [142, 120], [143, 121]]),
    SetOrderCase(x: 1023, y: 561, ring: 1, order: [[1023, 562], [1022, 560], [1024, 560], [1022, 562], [1023, 561], [1024, 562],
                    [1023, 560], [1024, 561], [1022, 561]]),
    SetOrderCase(x: 0, y: 512, ring: 1, order: [[1, 513], [0, 511], [-1, 512], [-1, 511], [1, 512], [1, 511], [0, 513],
                 [-1, 513], [0, 512]]),
    SetOrderCase(x: 0, y: 0, ring: 1, order: [[0, 1], [-1, -1], [0, 0], [-1, 1], [1, 1], [1, -1], [-1, 0], [1, 0], [0, -1]]),
    SetOrderCase(x: 569, y: 483, ring: 0, order: [[569, 483]]),
    SetOrderCase(x: 1117, y: 710, ring: 2, order: [[1118, 710], [1115, 708], [1115, 711], [1117, 708], [1116, 712], [1117, 711],
                    [1116, 709], [1119, 708], [1119, 711], [1118, 709], [1118, 712], [1117, 710],
                    [1116, 708], [1115, 710], [1116, 711], [1119, 710], [1118, 708], [1118, 711],
                    [1115, 709], [1116, 710], [1115, 712], [1117, 709], [1117, 712], [1119, 709],
                    [1119, 712]]),
]

@Test(arguments: setOrderCases)
func aNeighbourhoodIsWalkedInPythonsOrder(c: SetOrderCase) {
    var added: [(Int, Int)] = []
    for dx in -c.ring...c.ring { for dy in -c.ring...c.ring { added.append((c.x + dx, c.y + dy)) } }
    #expect(PySetOrder.order(added).map { [$0.0, $0.1] } == c.order)
}
