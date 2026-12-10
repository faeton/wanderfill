import Foundation
import WanderGeo
import WanderModel

// The series half of `plan/review.py`, from `harvest` to `recall`: which objects there are
// around the photos, which of them a ground photo is near, and how much of what is ticked
// already the same photos find. What comes out is a question for the owner and never an
// op: nothing is offered which no ground photo shows.

/// Where `harvest` reads series objects from: the `series2` layer, and whether a tile of it
/// did not arrive. `TileReader` is one; a test's answers from a script are another.
public protocol SeriesTileSource: Sendable {
    func seriesPoints(z: Int, x: Int, y: Int) async throws(GeoError) -> [SeriesPoint]
    func isFailed(_ key: TileKey) async -> Bool
}

extension TileReader: SeriesTileSource {}

/// `review.SeriesInfo`: one series as the live catalogue lists it.
public struct SeriesInfo: Sendable, Hashable {
    public let name: String
    public let items: [Int: String]

    public init(name: String, items: [Int: String]) {
        self.name = name
        self.items = items
    }
}

/// One object of one series, as the harvest keys it: `(series, item)`.
public struct SeriesObjectKey: Sendable, Hashable, Comparable {
    public let series: Int
    public let item: Int

    public init(series: Int, item: Int) {
        self.series = series
        self.item = item
    }

    public static func < (a: Self, b: Self) -> Bool { (a.series, a.item) < (b.series, b.item) }
}

/// `review.Candidate`: an unticked object with a ground photo near it. A question, not an
/// answer. `km` and `at` (the photo's own clock) are of the nearest ground photo.
public struct SeriesCandidate: Sendable, Hashable {
    public let series: Int
    public let item: Int
    public let seriesName: String
    public let name: String
    public let lat: Double
    public let lon: Double
    public let km: Double
    public let at: Moment
    public let photos: Int
    public let days: Int
    /// Sorted by code point.
    public let origins: [String]
    public let fastNear: Int
    public let conflict: Bool
    public let thin: Bool
    public let oneSpot: Bool
}

/// One series of `recall`: how many are ticked, how many of those the harvest has an
/// object for, and how many of them a ground photo is near at each radius.
public struct SeriesRecall: Sendable, Equatable {
    public let ticked: Int
    public let located: Int
    /// In the order the radii were given, a radius given twice once.
    public let found: [(radius: Double, count: Int)]
    /// Ticked and not found at the widest radius, rising.
    public let noPhoto: [Int]
    /// The airports only: the catalogue's names of `noPhoto`, in its order.
    public let noPhotoNames: [(item: Int, name: String)]?

    public static func == (a: Self, b: Self) -> Bool {
        a.ticked == b.ticked && a.located == b.located && a.noPhoto == b.noPhoto
            && a.found.map(\.radius) == b.found.map(\.radius) && a.found.map(\.count) == b.found.map(\.count)
            && a.noPhotoNames?.map(\.item) == b.noPhotoNames?.map(\.item)
            && a.noPhotoNames?.map(\.name) == b.noPhotoNames?.map(\.name)
    }
}

public enum SeriesCandidates {
    /// `SKIP_SERIES`: not offered, only counted.
    public static let skipSeries: Set<Int> = [-2, 12, 17, 60]
    /// `AIRPORT_SERIES` of `plan/series.py`.
    public static let airportSeries: Set<Int> = [5]
    public static let radiusKm = 2.0
    public static let thinKm = 1.0
    public static let zoom = 9

    static let kmPerDegree = TileMath.haversineKm(0.0, 0.0, 1.0, 0.0)
    static let mercatorLat = 85.05
    /// `math.radians` and `math.degrees` multiply by these.
    static let rad = Double.pi / 180.0
    static let deg = 180.0 / Double.pi

    // -- which objects there are --------------------------------------------------------

    /// `harvest`: objects by `(series, item)` around the photos, the first a tile gives of
    /// each, and how many tiles were not read. `order` is the order they were first seen.
    ///
    /// Each photo's tile is read with the ring around it, and with more rings where tiles
    /// are narrower than the radius, as near the poles. A tile that could not be read is not
    /// "nothing there": the count goes to the owner (R8).
    public static func harvest(
        _ shots: [Shot], reader: some SeriesTileSource, radiusKm: Double, zoom: Int = 9,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> (objects: [SeriesObjectKey: SeriesPoint], order: [SeriesObjectKey], unread: Int) {
        try checkRadius(radiusKm)
        let tiles = harvestTiles(shots, radiusKm: radiusKm, zoom: zoom)
        var objects: [SeriesObjectKey: SeriesPoint] = [:]
        var order: [SeriesObjectKey] = []
        var unread = 0
        for (done, t) in tiles.enumerated() {
            for p in try await reader.seriesPoints(z: zoom, x: t.x, y: t.y) {
                let key = SeriesObjectKey(series: p.seriesID, item: p.id)
                if objects[key] == nil {
                    objects[key] = p
                    order.append(key)
                }
            }
            if await reader.isFailed(TileKey("series2", zoom, t.x, t.y)) { unread += 1 }
            progress?(done + 1, tiles.count)
        }
        return (objects, order, unread)
    }

    /// The tiles `harvest` reads, sorted by x and then y.
    public static func harvestTiles(_ shots: [Shot], radiusKm: Double, zoom: Int) -> [(x: Int, y: Int)] {
        let n = 1 << zoom
        var tiles = Set<TileXYKey>()
        for s in shots where s.use != .none {
            let lat = pyMax(-mercatorLat, pyMin(mercatorLat, s.lat))
            let poleward = pyMin(mercatorLat, abs(lat) + radiusKm / kmPerDegree)
            let tileKm = 360.0 / Double(n) * kmPerDegree * cos(poleward * rad)
            let ring = max(1, Int(pyMin(radiusKm / tileKm, Double(n)).rounded(.up)))
            for t in TileMath.neighbourhood(lat: lat, lon: s.lon, z: zoom, ring: ring) where 0 <= t.y && t.y < n {
                tiles.insert(TileXYKey(x: ((t.x % n) + n) % n, y: t.y))
            }
        }
        return tiles.sorted { ($0.x, $0.y) < ($1.x, $1.y) }.map { (x: $0.x, y: $0.y) }
    }

    struct TileXYKey: Hashable { let x: Int, y: Int }

    // -- which of them a photo is near --------------------------------------------------

    /// `_check_radius`: Python's `ValueError`.
    public static func checkRadius(_ radiusKm: Double) throws(PyError) {
        guard radiusKm.isFinite && radiusKm >= 0 else {
            throw PyError("ValueError", "radius_km=\(PythonFloat.repr(radiusKm)) is not a distance in kilometres")
        }
    }

    /// `_lon`: Python's `(lon + 180.0) % 360.0 - 180.0`.
    static func wrapLon(_ lon: Double) -> Double { pyMod(lon + 180.0, 360.0) - 180.0 }

    /// Python's float `%`: the sign of the divisor.
    static func pyMod(_ a: Double, _ b: Double) -> Double {
        var m = fmod(a, b)
        if m != 0 {
            if (b < 0) != (m < 0) { m += b }
        } else {
            m = b < 0 ? -0.0 : 0.0
        }
        return m
    }

    /// `_proves`: a photo on the ground, and in a layover only for the airports.
    static func proves(_ s: Shot, _ series: Int) -> Bool {
        guard s.kind == .ground, s.takenUTC != nil else { return false }
        return s.use == .all || (s.use == .airports && airportSeries.contains(series))
    }

    /// `_Near`: the shots within a radius of a point, without measuring to all of them.
    /// Rows of latitude as tall as the radius, each sorted by longitude; the width of the
    /// window is worked out for each point, and wraps at the antimeridian.
    struct Near {
        let radiusKm: Double
        let reach: Double
        let height: Double
        var rows: [Int: (lons: [Double], shots: [Shot])] = [:]

        init(_ shots: [Shot], radiusKm: Double) throws(PyError) {
            try checkRadius(radiusKm)
            self.radiusKm = radiusKm
            reach = radiusKm / kmPerDegree + 1e-7  // floats: the window may be wider
            height = pyMax(reach, 0.01)
            var raw: [Int: [(Double, Shot)]] = [:]
            for s in shots where s.use != .none {
                raw[Self.row(s.lat, height), default: []].append((wrapLon(s.lon), s))
            }
            for (r, row) in raw {
                // `sort(key=...)` is stable.
                let sorted = row.enumerated().sorted { a, b in
                    a.element.0 < b.element.0 || (a.element.0 == b.element.0 && a.offset < b.offset)
                }.map(\.element)
                rows[r] = (sorted.map(\.0), sorted.map(\.1))
            }
        }

        static func row(_ lat: Double, _ height: Double) -> Int { Int((lat / height).rounded(.down)) }

        func width(_ lat: Double) -> Double {
            if abs(lat) + reach >= 90 { return 180.0 }
            let sine = sin(reach * rad) / cos(lat * rad)
            return asin(pyMin(1.0, sine)) * deg + 1e-7
        }

        /// `(km, shot)` for each shot in the radius, the edge included.
        func within(_ lat: Double, _ lon: Double) -> [(km: Double, shot: Shot)] {
            let x = wrapLon(lon), w = width(lat)
            var windows = [-360.0, 0.0, 360.0].map { (x - w + $0, x + w + $0) }
            if w >= 180.0 { windows = [(-180.0, 180.0)] }
            var out: [(km: Double, shot: Shot)] = []
            for r in Self.row(lat - reach, height)...Self.row(lat + reach, height) {
                guard let (lons, shots) = rows[r] else { continue }
                for (lo, hi) in windows {
                    let a = bisectLeft(lons, lo), b = bisectRight(lons, hi)
                    guard a < b else { continue }
                    for s in shots[a..<b] {
                        let km = TileMath.haversineKm(lat, lon, s.lat, s.lon)
                        if km <= radiusKm { out.append((km, s)) }
                    }
                }
            }
            return out
        }

        func bisectLeft(_ a: [Double], _ x: Double) -> Int {
            var lo = 0, hi = a.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if a[mid] < x { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }

        func bisectRight(_ a: [Double], _ x: Double) -> Int {
            var lo = 0, hi = a.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if x < a[mid] { hi = mid } else { lo = mid + 1 }
            }
            return lo
        }
    }

    // -- the ticked lists ---------------------------------------------------------------

    /// `_ids`, the half that reads them: ticked ids as numbers, for the site answers them as
    /// text too, and text equals none. A series given twice is the last one given, as a
    /// Python dict has it.
    public static func ids(_ raw: [(series: JSONValue, items: [JSONValue])]) throws(PyError) -> [Int: Set<Int>] {
        var out: [Int: Set<Int>] = [:]
        for (series, items) in raw {
            let s = try pyInt(series)
            var set = Set<Int>()
            for i in items { set.insert(try pyInt(i)) }
            out[s] = set
        }
        return out
    }

    /// `_ids`, the other half: every series of the catalogue must have a list. One that has
    /// none was not read, and as an empty list it would have everything in it offered again.
    static func requireLists(_ ticked: [Int: Set<Int>], _ catalogue: some Collection<Int>) throws(PyError) {
        let unread = Set(catalogue).subtracting(ticked.keys).sorted()
        guard unread.isEmpty else {
            throw PyError("PlanInvalid", "no ticked list for series "
                + unread.map(String.init).joined(separator: ", ")
                + "; read it first, for a list that was not read is not an empty one")
        }
    }

    /// Python's `int(x)` of a JSON value.
    static func pyInt(_ v: JSONValue) throws(PyError) -> Int {
        switch v {
        case .int(let n): return n
        case .bool(let b): return b ? 1 : 0
        case .double(let d):
            guard d.isFinite else {
                throw PyError(d.isNaN ? "ValueError" : "OverflowError",
                              d.isNaN ? "cannot convert float NaN to integer"
                                      : "cannot convert float infinity to integer")
            }
            let t = d.rounded(.towardZero)
            guard t >= -9.2e18, t <= 9.2e18 else { throw PyError("OverflowError", "too large") }
            return Int(t)
        case .string(let s):
            if let n = parseInt(s.codePointArray) { return n }
            throw PyError("ValueError", "invalid literal for int() with base 10: \(Py.repr(s))")
        default:
            throw PyError("TypeError", "int() argument must be a string, a bytes-like object or "
                          + "a real number, not '\(Py.typeName(v))'")
        }
    }

    /// `int(text)`: Python's white space around, a sign, ASCII digits with single
    /// underscores between them.
    static func parseInt(_ points: [UInt32]) -> Int? {
        var s = points[...]
        while let f = s.first, PyText.isSpace(f) { s.removeFirst() }
        while let l = s.last, PyText.isSpace(l) { s.removeLast() }
        var negative = false
        if let f = s.first, f == 0x2B || f == 0x2D {
            negative = f == 0x2D
            s.removeFirst()
        }
        var n = 0, wasDigit = false, any = false
        for c in s {
            if c == 0x5F {
                guard wasDigit else { return nil }
                wasDigit = false
                continue
            }
            guard (0x30...0x39).contains(c) else { return nil }
            let (m, o1) = n.multipliedReportingOverflow(by: 10)
            let (a, o2) = m.addingReportingOverflow(Int(c - 0x30))
            if o1 || o2 { return nil }
            n = a
            wasDigit = true
            any = true
        }
        return any && wasDigit ? (negative ? -n : n) : nil
    }

    // -- the offers ---------------------------------------------------------------------

    /// `_rank`: by series, then the ones with no `conflict` and no `oneSpot` first, the thin
    /// airports last in each of the two, then distance and id.
    static func rankLess(_ a: SeriesCandidate, _ b: SeriesCandidate) -> Bool {
        if a.series != b.series { return a.series < b.series }
        let fa = a.conflict || a.oneSpot, fb = b.conflict || b.oneSpot
        if fa != fb { return !fa }
        let ta = a.thin && airportSeries.contains(a.series), tb = b.thin && airportSeries.contains(b.series)
        if ta != tb { return !ta }
        if a.km != b.km { return a.km < b.km }
        return a.item < b.item
    }

    struct Spot: Hashable { let lat: Double, lon: Double }

    /// `find_candidates`: the unticked catalogue objects with a ground photo in the radius,
    /// in `_rank`'s order. An object the catalogue does not list is not offered, whatever
    /// the tile says. A catalogue series with no ticked list raises `PlanInvalid`.
    public static func findCandidates(
        _ shots: [Shot], objects: [SeriesObjectKey: SeriesPoint], catalogue: [Int: SeriesInfo],
        ticked: [Int: Set<Int>], radiusKm: Double = radiusKm, skip: Set<Int> = skipSeries
    ) throws(PyError) -> [SeriesCandidate] {
        let near = try Near(shots, radiusKm: radiusKm)
        try requireLists(ticked, catalogue.keys)
        var out: [SeriesCandidate] = []
        for (key, o) in objects {
            let series = key.series, item = key.item
            guard !skip.contains(series), let info = catalogue[series], let name = info.items[item] else { continue }
            if ticked[series]?.contains(item) == true { continue }
            let close = near.within(o.lat, o.lon)
            let proof = close.filter { proves($0.shot, series) }
            guard var best = proof.first else { continue }
            for p in proof.dropFirst() where nearer(p, than: best) { best = p }
            let km = best.km
            let days = Set(proof.map(\.shot.day))
            let origins = Set(proof.map(\.shot.origin.rawValue)).sorted(by: Evidence.codePointLess)
            out.append(SeriesCandidate(
                series: series, item: item, seriesName: info.name, name: name, lat: o.lat, lon: o.lon,
                km: km, at: best.shot.taken, photos: proof.count, days: days.count, origins: origins,
                fastNear: close.count { $0.shot.kind == .fast },
                conflict: close.contains { $0.shot.kind == .conflict && days.contains($0.shot.day) },
                thin: proof.count == 1 || km > thinKm,
                oneSpot: days.count > 1 && Set(proof.map { Spot(lat: $0.shot.lat, lon: $0.shot.lon) }).count == 1))
        }
        return out.sorted(by: rankLess)
    }

    /// `min((km, s.taken_utc, s.taken))`: strictly less, so the first of equals stays.
    private static func nearer(_ a: (km: Double, shot: Shot), than b: (km: Double, shot: Shot)) -> Bool {
        if a.km != b.km { return a.km < b.km }
        let ua = a.shot.takenUTC!, ub = b.shot.takenUTC!
        if ua != ub { return ua < ub }
        return a.shot.taken < b.shot.taken
    }

    /// `count_skipped`: how many unticked objects of each skipped series a ground photo is
    /// near, by series. So that "not offered" is said with a number and not read as
    /// "nothing there".
    public static func countSkipped(
        _ shots: [Shot], objects: [SeriesObjectKey: SeriesPoint], ticked: [Int: Set<Int>],
        radiusKm: Double = radiusKm, skip: Set<Int> = skipSeries
    ) throws(PyError) -> [(series: Int, count: Int)] {
        let near = try Near(shots, radiusKm: radiusKm)
        var out: [Int: Int] = [:]
        for (key, o) in objects {
            guard skip.contains(key.series), ticked[key.series]?.contains(key.item) != true else { continue }
            if near.within(o.lat, o.lon).contains(where: { proves($0.shot, key.series) }) {
                out[key.series, default: 0] += 1
            }
        }
        return out.sorted { $0.key < $1.key }.map { (series: $0.key, count: $0.value) }
    }

    /// `recall`: how much of what is already ticked the same photos find, per series,
    /// rising. Recall, not precision: what the page will miss, not how often it is right.
    public static func recall(
        _ shots: [Shot], objects: [SeriesObjectKey: SeriesPoint], ticked: [Int: Set<Int>],
        radii: [Double] = [0.2, 0.5, 1.0, 2.0], catalogue: [Int: SeriesInfo]
    ) throws(PyError) -> [(series: Int, recall: SeriesRecall)] {
        guard var widest = radii.first else {
            throw PyError("ValueError", "max() iterable argument is empty")
        }
        for r in radii.dropFirst() where r > widest { widest = r }
        let near = try Near(shots, radiusKm: widest)
        try requireLists(ticked, catalogue.keys)
        var distinct: [Double] = []
        for r in radii where !distinct.contains(where: { $0 == r }) { distinct.append(r) }
        var out: [(series: Int, recall: SeriesRecall)] = []
        for (series, items) in ticked.sorted(by: { $0.key < $1.key }) {
            var nearest: [Int: Double] = [:]
            let sortedItems = items.sorted()
            let located = sortedItems.filter { objects[SeriesObjectKey(series: series, item: $0)] != nil }
            for i in located {
                let o = objects[SeriesObjectKey(series: series, item: i)]!
                let kms = near.within(o.lat, o.lon).filter { proves($0.shot, series) }.map(\.km)
                if var m = kms.first {
                    for k in kms.dropFirst() where k < m { m = k }
                    nearest[i] = m
                }
            }
            let noPhoto = sortedItems.filter { nearest[$0] == nil }
            var names: [(item: Int, name: String)]?
            if airportSeries.contains(series), let info = catalogue[series] {
                names = noPhoto.compactMap { i in info.items[i].map { (item: i, name: $0) } }
            }
            out.append((series, SeriesRecall(
                ticked: items.count, located: located.count,
                found: distinct.map { r in (radius: r, count: nearest.values.count { $0 <= r }) },
                noPhoto: noPhoto, noPhotoNames: names)))
        }
        return out
    }

    // -- Python's min and max of two floats -----------------------------------------------

    /// `min(a, b)`: `b` only if it is less.
    static func pyMin(_ a: Double, _ b: Double) -> Double { b < a ? b : a }
    /// `max(a, b)`: `b` only if it is greater.
    static func pyMax(_ a: Double, _ b: Double) -> Double { b > a ? b : a }
}
