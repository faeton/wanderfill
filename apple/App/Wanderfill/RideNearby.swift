#if DEBUG
import Foundation

/// One series object's place, as `series-objects.bin` gives it: ids and a coordinate, no
/// name (the file holds none).
struct RideCatalogObject: Sendable, Hashable {
    let id: Int
    let series: Int
    let lat: Double
    let lon: Double
    /// The trip's own place ID for this object, `nm:<series>:<item>` (RideData).
    var key: String { "nm:\(series):\(id)" }
}

/// A catalogue object near the owner or near the route, that is not a stop of the trip.
struct RideNearbyHit: Sendable, Equatable, Identifiable {
    let object: RideCatalogObject
    /// From the fix, or off the route line.
    let distance: Double
    /// From the fix, degrees from true north; nil for a hit along the route.
    let bearing: Double?
    /// Along the route: which line and how far along it, in metres; nil from a fix.
    let route: Int?
    let along: Double?
    var id: String { object.key }
}

/// Every series object's place, bucketed in a grid of `cell` degrees so that a search
/// reads only the cells it needs: tens of thousands of points, a few dozen read a query.
struct RideCatalogIndex: Sendable {
    static let cell = 0.01
    static let columns = Int((360 / cell).rounded())
    let objects: [RideCatalogObject]
    private let cells: [Int64: [Int32]]

    init(_ objects: [RideCatalogObject]) {
        self.objects = objects
        var cells: [Int64: [Int32]] = [:]
        for (i, o) in objects.enumerated() { cells[Self.key(Self.row(o.lat), Self.column(o.lon)), default: []].append(Int32(i)) }
        self.cells = cells
    }

    static func row(_ lat: Double) -> Int { Int((lat / cell).rounded(.down)) }
    static func column(_ lon: Double) -> Int {
        let c = Int((lon / cell).rounded(.down))
        return ((c % columns) + columns) % columns
    }
    static func key(_ row: Int, _ column: Int) -> Int64 { Int64(row) << 32 | Int64(column) }

    /// The indices of the objects in the box, which may cross the antimeridian (`east` past
    /// 180, or `west` before -180): a superset of what is within it, never fewer.
    func candidates(south: Double, north: Double, west: Double, east: Double, into out: inout Set<Int32>) {
        let r0 = Self.row(max(-90, south)), r1 = Self.row(min(90, north))
        let width = east - west
        let c0 = Int((west / Self.cell).rounded(.down))
        let span = width >= 360 ? Self.columns : Int((east / Self.cell).rounded(.down)) - c0 + 1
        for r in r0...r1 {
            for step in 0..<min(span, Self.columns) {
                let c = (((c0 + step) % Self.columns) + Self.columns) % Self.columns
                if let found = cells[Self.key(r, c)] { out.formUnion(found) }
            }
        }
    }
}

enum RideNearby {
    /// While a trip runs: how far to look around the fix, and how many to show.
    static let aroundRadius = 2_000.0
    static let aroundLimit = 6
    /// While stopped: how far off the drawn route an object may be.
    static let corridor = 500.0
    /// A new list from a fix only after moving this far or this long since the last one.
    static let refreshMetres = 25.0
    static let refreshSeconds: TimeInterval = 20
    /// Distances in one bucket keep their previous order: the list does not swap two rows
    /// whose distances differ by GPS noise.
    static let orderBucket = 50.0

    /// The trip's own objects: every place ID of the plan (both days), `nm:<series>:<item>`.
    static func tripKeys(_ places: [RidePlace]) -> Set<String> {
        Set(places.map(\.id).filter { $0.hasPrefix("nm:") })
    }

    /// The objects within `radius` metres of a point that are not trip places, nearest
    /// first (ties by series then id), at most `limit`.
    static func around(_ index: RideCatalogIndex, lat: Double, lon: Double, radius: Double,
                       excluding: Set<String>, limit: Int = .max) -> [RideNearbyHit] {
        let dLat = radius / RideApproach.earthRadius * 180 / .pi
        let cosLat = max(0.000_1, cos(min(89.9, abs(lat) + dLat) * .pi / 180))
        let dLon = min(180, dLat / cosLat)
        var found = Set<Int32>()
        index.candidates(south: lat - dLat, north: lat + dLat, west: lon - dLon, east: lon + dLon, into: &found)
        var hits: [RideNearbyHit] = []
        for i in found {
            let o = index.objects[Int(i)]
            guard !excluding.contains(o.key) else { continue }
            let d = RideApproach.distance(lat, lon, o.lat, o.lon)
            guard d <= radius else { continue }
            hits.append(RideNearbyHit(object: o, distance: d, bearing: RideApproach.bearing(lat, lon, o.lat, o.lon),
                                      route: nil, along: nil))
        }
        hits.sort { ($0.distance, $0.object.series, $0.object.id) < ($1.distance, $1.object.series, $1.object.id) }
        return Array(hits.prefix(limit))
    }

    /// The objects within `width` metres of the route's lines that are not trip places, in
    /// the order the route passes them, each with its distance off the line.
    static func alongRoute(_ index: RideCatalogIndex, routes: [[RideCoordinate]], width: Double,
                           excluding: Set<String>) -> [RideNearbyHit] {
        var best: [Int32: (distance: Double, route: Int, along: Double)] = [:]
        for (r, line) in routes.enumerated() {
            var along = 0.0
            for (a, b) in zip(line, line.dropFirst()) {
                for (pa, pb, start) in pieces(a, b, from: along) {
                    let dLat = width / RideApproach.earthRadius * 180 / .pi
                    let bLon = pa.longitude + wrapped(pb.longitude - pa.longitude)
                    let cosLat = max(0.000_1, cos(min(89.9, max(abs(pa.latitude), abs(pb.latitude)) + dLat) * .pi / 180))
                    let dLon = min(180, dLat / cosLat)
                    var found = Set<Int32>()
                    index.candidates(south: min(pa.latitude, pb.latitude) - dLat, north: max(pa.latitude, pb.latitude) + dLat,
                                     west: min(pa.longitude, bLon) - dLon, east: max(pa.longitude, bLon) + dLon, into: &found)
                    for i in found {
                        let o = index.objects[Int(i)]
                        guard !excluding.contains(o.key) else { continue }
                        let s = segment(o.lat, o.lon, pa, pb)
                        guard s.distance <= width else { continue }
                        let at = start + s.along
                        if let old = best[i], old.distance <= s.distance { continue }
                        best[i] = (s.distance, r, at)
                    }
                }
                along += RideApproach.distance(a.latitude, a.longitude, b.latitude, b.longitude)
            }
        }
        return best.map { i, v in
            RideNearbyHit(object: index.objects[Int(i)], distance: v.distance, bearing: nil, route: v.route, along: v.along)
        }.sorted { ($0.route ?? 0, $0.along ?? 0, $0.object.series, $0.object.id)
            < ($1.route ?? 0, $1.along ?? 0, $1.object.series, $1.object.id) }
    }

    /// A route segment cut into pieces of at most 5 km, so that a long straight line does
    /// not make a search box the size of a country. Each piece with where it starts.
    static func pieces(_ a: RideCoordinate, _ b: RideCoordinate, from start: Double)
        -> [(RideCoordinate, RideCoordinate, Double)] {
        let length = RideApproach.distance(a.latitude, a.longitude, b.latitude, b.longitude)
        let n = max(1, Int((length / 5_000).rounded(.up)))
        let dLon = wrapped(b.longitude - a.longitude)
        func at(_ f: Double) -> RideCoordinate {
            var lon = a.longitude + dLon * f
            if lon > 180 { lon -= 360 } else if lon < -180 { lon += 360 }
            return RideCoordinate(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: lon)
        }
        return (0..<n).map { k in (at(Double(k) / Double(n)), at(Double(k + 1) / Double(n)), start + length * Double(k) / Double(n)) }
    }

    /// A longitude difference the short way round, -180 ..< 180.
    static func wrapped(_ dLon: Double) -> Double {
        let r = RideApproach.normalized(dLon)
        return r >= 180 ? r - 360 : r
    }

    /// Distance from a point to a segment, and how far along the segment its nearest point
    /// is, both in metres, on a plane laid flat at the point: good to well under a metre
    /// for the 5 km pieces it is given.
    static func segment(_ lat: Double, _ lon: Double, _ a: RideCoordinate, _ b: RideCoordinate)
        -> (distance: Double, along: Double) {
        let k = RideApproach.earthRadius * .pi / 180
        let c = cos(lat * .pi / 180)
        // The piece's ends unwrapped against each other, then the point against the piece:
        // wrapping each end against the point alone put the two ends of a piece across 180°
        // on opposite sides of a point at 0°, and drew the piece through it.
        let aLon = a.longitude, bLon = aLon + wrapped(b.longitude - aLon)
        let mid = (aLon + bLon) / 2
        let pLon = mid + wrapped(lon - mid)
        let ax = (aLon - pLon) * k * c, ay = (a.latitude - lat) * k
        let bx = (bLon - pLon) * k * c, by = (b.latitude - lat) * k
        let vx = bx - ax, vy = by - ay
        let len2 = vx * vx + vy * vy
        let t = len2 == 0 ? 0 : max(0, min(1, -(ax * vx + ay * vy) / len2))
        let px = ax + t * vx, py = ay + t * vy
        return ((px * px + py * py).squareRoot(), t * len2.squareRoot())
    }

    /// The nearest distance from a point to any of the route's lines, in metres; infinity
    /// with no line.
    static func offRoute(_ lat: Double, _ lon: Double, routes: [[RideCoordinate]]) -> Double {
        var best = Double.infinity
        for line in routes {
            if line.count == 1 { best = min(best, RideApproach.distance(lat, lon, line[0].latitude, line[0].longitude)) }
            for (a, b) in zip(line, line.dropFirst()) {
                for (pa, pb, _) in pieces(a, b, from: 0) { best = min(best, segment(lat, lon, pa, pb).distance) }
            }
        }
        return best
    }

    // MARK: the list under a thumb

    /// Whether a new fix should make a new list: moved far enough, or long enough since.
    static func shouldRefresh(lastLat: Double?, lastLon: Double?, lastAt: Date?,
                              lat: Double, lon: Double, at: Date) -> Bool {
        guard let lastLat, let lastLon, let lastAt else { return true }
        return RideApproach.distance(lastLat, lastLon, lat, lon) >= refreshMetres
            || at.timeIntervalSince(lastAt) >= refreshSeconds
    }

    /// Nearest first by buckets of `orderBucket` metres; within a bucket, the order the
    /// list had before, then the distance. A row moves only when it changes bucket.
    static func stableOrder(_ hits: [RideNearbyHit], previous: [String]) -> [RideNearbyHit] {
        let rank = Dictionary(previous.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return hits.sorted {
            let a = Int($0.distance / orderBucket), b = Int($1.distance / orderBucket)
            if a != b { return a < b }
            let ra = rank[$0.id] ?? .max, rb = rank[$1.id] ?? .max
            if ra != rb { return ra < rb }
            return ($0.distance, $0.id) < ($1.distance, $1.id)
        }
    }

    // MARK: names the trip itself gives

    /// Series names as the imported notes write them ("Waterfalls (серия 68), id 101").
    static func seriesNames(_ places: [RidePlace]) -> [Int: String] {
        guard let re = try? NSRegularExpression(pattern: #"([^\n(]+?)\s*\(серия\s+(\d+)\)"#) else { return [:] }
        var out: [Int: String] = [:]
        for place in places {
            let text = place.notes
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let n = Range(m.range(at: 1), in: text), let s = Range(m.range(at: 2), in: text),
                      let series = Int(text[s]) else { continue }
                let name = text[n].trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, out[series] == nil { out[series] = name }
            }
        }
        return out
    }

    /// A made-up catalogue for the UI tests: `series,id,lat,lon` joined by `;`.
    static func parseTestObjects(_ text: String) -> [RideCatalogObject] {
        text.split(separator: ";").compactMap { row in
            let f = row.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count == 4, let s = Int(f[0]), let i = Int(f[1]), let lat = Double(f[2]), let lon = Double(f[3]) else { return nil }
            return RideCatalogObject(id: i, series: s, lat: lat, lon: lon)
        }
    }
}

/// Whether the drawn route comes within a radius of each stop's pin: a fact about the
/// line as imported, to choose an alert radius by before starting. It says nothing of the
/// roads, of where one can stop, or of any visit.
enum RideReach {
    static let radii: [Double] = [50, 100, 200, 300, 500, 1_000]

    /// For each stop that alerts (not an area label), whether any of its places is within
    /// `radius` of any route line.
    static func reach(_ stops: [RideStop], routes: [[RideCoordinate]], radius: Double) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: stops.filter { !$0.isReference }.map { stop in
            (stop.id, offRoute(stop, routes: routes) <= radius)
        })
    }

    static func offRoute(_ stop: RideStop, routes: [[RideCoordinate]]) -> Double {
        stop.places.filter { !$0.isReference }
            .map { RideNearby.offRoute($0.coordinate.latitude, $0.coordinate.longitude, routes: routes) }
            .min() ?? .infinity
    }

    /// How many stops each radius reaches, from the stops' distances off the route.
    static func counts(_ stops: [RideStop], routes: [[RideCoordinate]], radii: [Double] = radii)
        -> (total: Int, reached: [(radius: Double, stops: Int)]) {
        let off = stops.filter { !$0.isReference }.map { offRoute($0, routes: routes) }
        return (off.count, radii.map { r in (r, off.filter { $0 <= r }.count) })
    }

    /// "At 100 m the drawn route reaches 7 of 18 stops; at 300 m, 14 …".
    static func summary(total: Int, reached: [(radius: Double, stops: Int)]) -> String {
        guard let first = reached.first else { return "" }
        let rest = reached.dropFirst().map { "at \(label($0.radius)), \($0.stops)" }
        return (["At \(label(first.radius)) the drawn route reaches \(first.stops) of \(total) stops"] + rest)
            .joined(separator: "; ") + "."
    }

    static func label(_ radius: Double) -> String {
        radius >= 1000 ? "\(Int(radius / 1000)) km" : "\(Int(radius)) m"
    }
}
#endif
