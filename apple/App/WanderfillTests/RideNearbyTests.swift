import XCTest
@testable import Wanderfill

/// The nearby search over a made-up catalogue, and how far the drawn route reaches.
final class RideNearbyTests: XCTestCase {
    private let base = (lat: -27.1, lon: -109.4)
    /// Metres north of the base point, in degrees.
    private func north(_ m: Double) -> Double { base.lat + m / 111_195 }
    private func east(_ m: Double) -> Double { base.lon + m / (111_195 * cos(base.lat * .pi / 180)) }

    private func catalogue() -> RideCatalogIndex {
        RideCatalogIndex([
            RideCatalogObject(id: 101, series: 68, lat: base.lat, lon: base.lon),          // a stop of the trip
            RideCatalogObject(id: 201, series: 68, lat: north(300), lon: base.lon),
            RideCatalogObject(id: 202, series: 26, lat: base.lat, lon: east(120)),
            RideCatalogObject(id: 203, series: 26, lat: north(-900), lon: east(900)),
            RideCatalogObject(id: 204, series: 26, lat: north(5_000), lon: base.lon),      // far
            RideCatalogObject(id: 101, series: 26, lat: north(50), lon: base.lon),         // same id, other series
        ])
    }

    func testAroundExcludesTheTripsOwnObjectsAndOrdersByDistance() {
        let hits = RideNearby.around(catalogue(), lat: base.lat, lon: base.lon, radius: 2_000, excluding: ["nm:68:101"])
        XCTAssertEqual(hits.map(\.id), ["nm:26:101", "nm:26:202", "nm:68:201", "nm:26:203"])
        XCTAssertEqual(hits[2].distance, 300, accuracy: 1)
        XCTAssertEqual(RideApproach.word(hits[2].bearing!), "north")
        XCTAssertEqual(RideApproach.word(hits[1].bearing!), "east")
        XCTAssertEqual(RideApproach.word(hits[3].bearing!), "south-east")
        XCTAssertEqual(RideNearby.around(catalogue(), lat: base.lat, lon: base.lon, radius: 2_000,
                                         excluding: [], limit: 2).map(\.id), ["nm:68:101", "nm:26:101"])
    }

    func testTripKeysAreTheNomadManiaPlaceIDs() {
        let places = [RidePlace(id: "nm:68:101", name: "A", notes: "Waterfalls (серия 68), id 101", style: "",
                                coordinate: RideCoordinate(latitude: -27.1, longitude: -109.4), order: 1),
                      RidePlace(id: "kml:abc", name: "B", notes: "", style: "",
                                coordinate: RideCoordinate(latitude: -27.1, longitude: -109.4), order: 2)]
        XCTAssertEqual(RideNearby.tripKeys(places), ["nm:68:101"])
        XCTAssertEqual(RideNearby.seriesNames(places), [68: "Waterfalls"])
    }

    func testAroundAcrossTheAntimeridian() {
        let index = RideCatalogIndex([RideCatalogObject(id: 1, series: 1, lat: -16, lon: -179.995),
                                      RideCatalogObject(id: 2, series: 1, lat: -16, lon: 179.0)])
        let hits = RideNearby.around(index, lat: -16, lon: 179.995, radius: 2_000, excluding: [])
        XCTAssertEqual(hits.map(\.object.id), [1])
        XCTAssertEqual(RideApproach.word(hits[0].bearing!), "east")
    }

    func testCorridorAlongTheRouteInRouteOrder() {
        // A route from south to north along the base meridian, 2 km long.
        let route = [RideCoordinate(latitude: north(-1_000), longitude: base.lon),
                     RideCoordinate(latitude: north(0), longitude: base.lon),
                     RideCoordinate(latitude: north(1_000), longitude: base.lon)]
        let hits = RideNearby.alongRoute(catalogue(), routes: [route], width: 500, excluding: ["nm:68:101"])
        // 203 is 900 m off the line; 204 is beyond its end.
        XCTAssertEqual(hits.map(\.id), ["nm:26:202", "nm:26:101", "nm:68:201"])
        XCTAssertEqual(hits[0].distance, 120, accuracy: 1)
        XCTAssertEqual(hits[1].distance, 0, accuracy: 0.5)
        XCTAssertEqual(hits[2].along ?? 0, 1_300, accuracy: 2)
        XCTAssertNil(hits[0].bearing)
    }

    func testCorridorAcrossTheAntimeridian() {
        let route = [RideCoordinate(latitude: -16, longitude: 179.98), RideCoordinate(latitude: -16, longitude: -179.98)]
        let index = RideCatalogIndex([RideCatalogObject(id: 1, series: 1, lat: -15.999, lon: 180.0),
                                      RideCatalogObject(id: 2, series: 1, lat: -15.999, lon: 0)])
        let hits = RideNearby.alongRoute(index, routes: [route], width: 500, excluding: [])
        XCTAssertEqual(hits.map(\.object.id), [1])
        XCTAssertEqual(hits[0].distance, 111, accuracy: 1)
    }

    func testStableOrderKeepsRowsWithinABucketAndRefreshNeedsMovement() {
        func hit(_ id: Int, _ d: Double) -> RideNearbyHit {
            RideNearbyHit(object: RideCatalogObject(id: id, series: 1, lat: 0, lon: 0), distance: d, bearing: 0, route: nil, along: nil)
        }
        // 2 was ahead of 1; both now in the 100–150 m bucket: 2 stays ahead.
        let kept = RideNearby.stableOrder([hit(1, 110), hit(2, 130), hit(3, 20)], previous: ["nm:1:2", "nm:1:1"])
        XCTAssertEqual(kept.map(\.object.id), [3, 2, 1])
        // 1 moved a bucket nearer: it goes ahead.
        let moved = RideNearby.stableOrder([hit(1, 90), hit(2, 130)], previous: ["nm:1:2", "nm:1:1"])
        XCTAssertEqual(moved.map(\.object.id), [1, 2])

        let t = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(RideNearby.shouldRefresh(lastLat: nil, lastLon: nil, lastAt: nil, lat: 0, lon: 0, at: t))
        XCTAssertFalse(RideNearby.shouldRefresh(lastLat: base.lat, lastLon: base.lon, lastAt: t,
                                                lat: north(10), lon: base.lon, at: t.addingTimeInterval(5)))
        XCTAssertTrue(RideNearby.shouldRefresh(lastLat: base.lat, lastLon: base.lon, lastAt: t,
                                               lat: north(30), lon: base.lon, at: t.addingTimeInterval(5)))
        XCTAssertTrue(RideNearby.shouldRefresh(lastLat: base.lat, lastLon: base.lon, lastAt: t,
                                               lat: north(10), lon: base.lon, at: t.addingTimeInterval(25)))
    }

    func testFiftyThousandPointsStayFast() {
        // A made-up catalogue: 50,000 points over a 2° square around the base, deterministic.
        var seed: UInt64 = 42
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        let objects = (0..<50_000).map { i in
            RideCatalogObject(id: i, series: i % 70, lat: base.lat - 1 + 2 * next(), lon: base.lon - 1 + 2 * next())
        }
        let started = Date()
        let index = RideCatalogIndex(objects)
        let built = Date()
        var total = 0
        for k in 0..<100 {
            total += RideNearby.around(index, lat: base.lat + Double(k) * 0.001, lon: base.lon, radius: 2_000,
                                       excluding: [], limit: 6).count
        }
        let queried = Date()
        let route = (0...200).map { RideCoordinate(latitude: base.lat - 0.5 + Double($0) * 0.005, longitude: base.lon + 0.002 * Double($0 % 7)) }
        let along = RideNearby.alongRoute(index, routes: [route], width: 500, excluding: [])
        let corridor = Date()
        let buildMs = built.timeIntervalSince(started) * 1000
        let queryMs = queried.timeIntervalSince(built) * 1000 / 100
        let corridorMs = corridor.timeIntervalSince(queried) * 1000
        print("RideNearby 50,000 points: index \(Int(buildMs)) ms, one query \(String(format: "%.2f", queryMs)) ms, "
              + "a 111 km route's corridor \(Int(corridorMs)) ms (\(along.count) objects)")
        XCTAssertGreaterThan(total, 0)
        XCTAssertGreaterThan(along.count, 0)
        // Generous bounds for a shared simulator: a query is a few cells, not 50,000 points.
        XCTAssertLessThan(queryMs, 20)
        XCTAssertLessThan(buildMs, 2_000)
        XCTAssertLessThan(corridorMs, 2_000)
        // The corridor finds what a brute-force scan of every point against every segment
        // finds (the segments are under 5 km, so each is one piece). Points more than
        // 0.01° of latitude (1.1 km) beyond the route's ends cannot be within 500 m.
        let brute = objects.filter { o in
            guard o.lat > route[0].latitude - 0.01, o.lat < route[route.count - 1].latitude + 0.01 else { return false }
            return zip(route, route.dropFirst()).contains { RideNearby.segment(o.lat, o.lon, $0, $1).distance <= 500 }
        }.count
        XCTAssertEqual(along.count, brute)
    }

    func testReachByRadiusOnAMadeUpRoute() throws {
        let kml = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Reach</name>
        <Placemark><name>A</name><description>остановка 1 из 4</description><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
        <Placemark><name>B</name><description>остановка 2 из 4</description><Point><coordinates>\(east(150)),\(north(500)),0</coordinates></Point></Placemark>
        <Placemark><name>C</name><description>остановка 3 из 4</description><Point><coordinates>\(east(-280)),\(north(800)),0</coordinates></Point></Placemark>
        <Placemark><name>D</name><description>остановка 4 из 4</description><Point><coordinates>\(east(1_500)),\(north(900)),0</coordinates></Point></Placemark>
        <Placemark><name>Label</name><styleUrl>#label</styleUrl><Point><coordinates>-109.3,-27.0,0</coordinates></Point></Placemark>
        <Placemark><name>Route</name><LineString><coordinates>-109.4,\(north(-100)) -109.4,\(north(1_000))</coordinates></LineString></Placemark>
        </Document></kml>
        """
        let plan = try RidePlan.parse(Data(kml.utf8))
        let at100 = RideReach.reach(plan.stops, routes: plan.routes, radius: 100)
        XCTAssertEqual(at100.count, 4, "the area label is not counted")
        XCTAssertEqual(at100.values.filter { $0 }.count, 1)
        let counts = RideReach.counts(plan.stops, routes: plan.routes, radii: [100, 200, 300, 2_000])
        XCTAssertEqual(counts.total, 4)
        XCTAssertEqual(counts.reached.map(\.stops), [1, 2, 3, 4])
        XCTAssertEqual(RideReach.summary(total: counts.total, reached: counts.reached),
                       "At 100 m the drawn route reaches 1 of 4 stops; at 200 m, 2; at 300 m, 3; at 2 km, 4.")
        XCTAssertTrue(RideReach.counts(plan.stops, routes: []).reached.allSatisfy { $0.stops == 0 })
    }

    func testAFarPointIsNotOnARoutePieceAcrossTheAntimeridian() {
        let route = [RideCoordinate(latitude: 0, longitude: 179.99), RideCoordinate(latitude: 0, longitude: -179.99)]
        XCTAssertGreaterThan(RideNearby.offRoute(0, 0, routes: [route]), 1_000_000)
        XCTAssertEqual(RideNearby.offRoute(0.001, 180, routes: [route]), 111, accuracy: 1)
        XCTAssertEqual(RideNearby.offRoute(0.001, -179.995, routes: [route]), 111, accuracy: 1)
        XCTAssertGreaterThan(RideNearby.offRoute(0, 179.0, routes: [route]), 100_000)
    }

    func testReachReadoutOnARouteAcrossTheAntimeridian() throws {
        let kml = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Dateline</name>
        <Placemark><name>Near</name><description>остановка 1 из 3</description><Point><coordinates>180.0,-16.0008,0</coordinates></Point></Placemark>
        <Placemark><name>Other side</name><description>остановка 2 из 3</description><Point><coordinates>-179.995,-15.9985,0</coordinates></Point></Placemark>
        <Placemark><name>Far</name><description>остановка 3 из 3</description><Point><coordinates>0.0,-16.0,0</coordinates></Point></Placemark>
        <Placemark><name>Route</name><LineString><coordinates>179.98,-16 -179.98,-16</coordinates></LineString></Placemark>
        </Document></kml>
        """
        let plan = try RidePlan.parse(Data(kml.utf8))
        let counts = RideReach.counts(plan.stops, routes: plan.routes, radii: [50, 100, 200, 1_000])
        XCTAssertEqual(counts.total, 3)
        XCTAssertEqual(counts.reached.map(\.stops), [0, 1, 2, 2], "the stop at 0° is never on a route at 180°")
        XCTAssertEqual(RideReach.summary(total: counts.total, reached: counts.reached),
                       "At 50 m the drawn route reaches 0 of 3 stops; at 100 m, 1; at 200 m, 2; at 1 km, 2.")
    }

    @MainActor func testPlanKeyChangesWithAMiddleVertexOrAMovedStop() throws {
        func plan(_ middle: String, _ stop: String) throws -> RidePlan {
            try RidePlan.parse(Data("""
            <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>K</name>
            <Placemark><name>A</name><description>Test (серия 68), id 101</description><Point><coordinates>\(stop),0</coordinates></Point></Placemark>
            <Placemark><name>Route</name><LineString><coordinates>-109.4,-27.2 \(middle) -109.4,-27.0</coordinates></LineString></Placemark>
            </Document></kml>
            """.utf8))
        }
        let base = try plan("-109.4,-27.1", "-109.4,-27.1")
        XCTAssertEqual(RideNearbyStore.planKey(base), RideNearbyStore.planKey(try plan("-109.4,-27.1", "-109.4,-27.1")))
        XCTAssertNotEqual(RideNearbyStore.planKey(base), RideNearbyStore.planKey(try plan("-109.41,-27.1", "-109.4,-27.1")))
        let moved = try plan("-109.4,-27.1", "-109.4,-27.15")
        XCTAssertEqual(moved.places[0].id, base.places[0].id, "a stable id")
        XCTAssertNotEqual(RideNearbyStore.planKey(base), RideNearbyStore.planKey(moved))
    }

    func testTestObjectsParse() {
        XCTAssertEqual(RideNearby.parseTestObjects("68,501,-27.1,-109.4; bad;26,7,1,2"),
                       [RideCatalogObject(id: 501, series: 68, lat: -27.1, lon: -109.4),
                        RideCatalogObject(id: 7, series: 26, lat: 1, lon: 2)])
    }
}
