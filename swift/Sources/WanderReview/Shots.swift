import Foundation
import WanderGeo
import WanderModel

// The first part of `plan/review.py`: which photos are on the ground, what the owner says
// about stretches of them, and the owner's glasses held against the owner's camera. The
// trips review and the series review both start here.

/// What the speed around a photo says (`review.Kind`).
public enum ShotKind: String, Sendable, Hashable {
    case ground, fast, conflict
    case againstCamera = "against_camera"
    case untimed
}

/// What the owner says a photo may be used for (`review.Use`).
public enum ShotUse: String, Sendable, Hashable {
    case all, airports, none
}

/// `review.Span`: dates and a box in which photos prove less than they seem to (`airports`),
/// or nothing (`none`). `west > east` is a box across the antimeridian.
public struct Span: Sendable, Hashable {
    public enum Use: String, Sendable, Hashable { case none, airports }

    public let first: Day, last: Day
    public let west: Double, south: Double, east: Double, north: Double
    public let why: String
    public let use: Use

    public init(first: Day, last: Day, west: Double, south: Double, east: Double, north: Double,
                why: String, use: Use) {
        self.first = first
        self.last = last
        self.west = west
        self.south = south
        self.east = east
        self.north = north
        self.why = why
        self.use = use
    }

    /// Both dates and all four edges are inside. 180 and -180 are one meridian.
    public func covers(_ day: Day, lat: Double, lon: Double) -> Bool {
        guard first <= day, day <= last, south <= lat, lat <= north else { return false }
        let east = west > self.east ? self.east + 360 : self.east
        return [lon, lon - 360, lon + 360].contains { west <= $0 && $0 <= east }
    }

    /// `load_spans`: the owner's spans file, strictly, or `PlanInvalid` in Python's words.
    public static func load(_ data: [UInt8], path: String) throws(PlanLoadError) -> [Span] {
        let raw: JSONValue
        do {
            var options = JSONParser.Options.python
            options.refuseRepeatedKeys = true  // `object_pairs_hook=_no_repeats`
            raw = try JSONParser.parse(data, options)
        } catch {
            throw .invalid("\(path): not a readable spans file (\(error))")
        }
        guard case .array(let rows) = raw else {
            throw .invalid("\(path): a spans file is a JSON list, not \(Py.typeName(raw))")
        }
        var out: [Span] = []
        for (i, row) in rows.enumerated() {
            switch of(row) {
            case .success(let span): out.append(span)
            case .failure(let message): throw .invalid("\(path): [\(i)]: \(message.text)")
            }
        }
        return out
    }

    struct Message: Error { let text: String }

    static let fields = ["from", "to", "bbox", "why", "use"]

    /// `_span_of`
    static func of(_ row: JSONValue) -> Result<Span, Message> {
        guard case .object(let o) = row else { return .failure(Message(text: "\(Py.r(row)) is not an object")) }
        for name in fields where o[name] == nil {
            return .failure(Message(text: "has no '\(name)'"))
        }
        for e in o.entries where !fields.contains(where: { JSONString($0) == e.key }) {
            return .failure(Message(text: "has a field \(Py.r(.string(e.key))); a span has only "
                + fields.joined(separator: ", ")))
        }
        let first: Day, last: Day
        switch (day(o, "from"), day(o, "to")) {
        case (.failure(let m), _), (_, .failure(let m)): return .failure(m)
        case (.success(let a), .success(let b)): (first, last) = (a, b)
        }
        if first > last { return .failure(Message(text: "starts \(first) after it ends \(last)")) }
        let box = o["bbox"]!
        guard case .array(let edges) = box, edges.count == 4,
              edges.allSatisfy({
                  switch $0 { case .int, .double, .bigInt: true; default: false }
              })
        else {
            return .failure(Message(text: "bbox must be [west, south, east, north] in degrees, not \(Py.r(box))"))
        }
        let v = edges.map { e -> Double in
            switch e {
            case .int(let n): Double(n)
            case .double(let d): d
            case .bigInt(let digits): Double(digits) ?? .nan
            default: .nan
            }
        }
        let (west, south, east, north) = (v[0], v[1], v[2], v[3])
        guard -180 <= west, west <= 180, -180 <= east, east <= 180, -90 <= south, south <= north, north <= 90 else {
            return .failure(Message(text: "bbox \(Py.r(box)) is not [west, south, east, north] on this planet"))
        }
        let why = o["why"]!, use = o["use"]!
        guard case .string(let w) = why, !Py.text(w).isEmpty, !isBlank(w) else {
            return .failure(Message(text: "why must say something, not \(Py.r(why))"))
        }
        guard case .string(let u) = use, let kind = Use(rawValue: Py.text(u)), JSONString(kind.rawValue) == u else {
            return .failure(Message(text: "use must be one of none, airports, not \(Py.r(use))"))
        }
        return .success(Span(first: first, last: last, west: west, south: south, east: east, north: north,
                             why: Py.text(w), use: kind))
    }

    /// `not why.strip()`: Python's whitespace.
    private static func isBlank(_ s: JSONString) -> Bool {
        s.codePointArray.allSatisfy { PyText.isSpace($0) }
    }

    /// `_day`
    private static func day(_ o: JSONObject, _ name: String) -> Result<Day, Message> {
        switch Validate.parseWhen(o[name]!) {
        case .failure(let e): return .failure(Message(text: "\(name): \(e.message)"))
        case .success(.date(let d)): return .success(d)
        case .success: return .failure(Message(text: "\(name): \(Py.r(o[name]!)) is not YYYY-MM-DD"))
        }
    }
}

/// `review.Shot`: one photo, with what it may be used for. `taken` dates it, `takenUTC`
/// orders it. Only a `ground` shot is proof, and only as far as `use` lets it.
public struct Shot: Sendable, Hashable {
    public let taken: Moment
    public let takenUTC: Moment?
    public let lat: Double
    public let lon: Double
    public let origin: Origin
    public var kind: ShotKind
    public var use: ShotUse
    /// `use` is `none` because the photo is after `until`.
    public let late: Bool
    public let id: String
    public let zone: Int?

    public init(taken: Moment, takenUTC: Moment?, lat: Double, lon: Double, origin: Origin,
                kind: ShotKind, use: ShotUse, late: Bool = false, id: String = "", zone: Int? = nil) {
        self.taken = taken
        self.takenUTC = takenUTC
        self.lat = lat
        self.lon = lon
        self.origin = origin
        self.kind = kind
        self.use = use
        self.late = late
        self.id = id
        self.zone = zone
    }

    public var day: Day { taken.day }
}

/// The speeds `grade_shots` grades by (`default_speeds()`, `_SPEEDS`).
public struct ShotSpeeds: Sendable, Hashable {
    public var fastKmh = 150.0
    public var minLegKm = 1.0
    public var impossibleKmh = 1200.0
    public var impossibleKm = 100.0
    public var burstMinutes = 10.0

    public init(fastKmh: Double = 150.0, minLegKm: Double = 1.0, impossibleKmh: Double = 1200.0,
                impossibleKm: Double = 100.0, burstMinutes: Double = 10.0) {
        self.fastKmh = fastKmh
        self.minLegKm = minLegKm
        self.impossibleKmh = impossibleKmh
        self.impossibleKm = impossibleKm
        self.burstMinutes = burstMinutes
    }
}

public enum Shots {
    /// `CROSS_KM`: nearer than this, a glasses shot and the camera are the same place.
    public static let crossKm = 10.0
    /// `CROSS_HOURS`: how far apart in time a camera photo is still a witness.
    public static let crossHours = 1.0

    /// `grade_shots`: every photo, in UTC order and the untimed ones last, with its kind and
    /// use. Pass one camera's whole sequence; see the Python for why each rule is so.
    public static func grade(_ assets: [PhotoAsset], spans: [Span], until: Day? = nil,
                             speeds: ShotSpeeds = ShotSpeeds()) -> [Shot]
    {
        var timed = assets.filter { $0.takenUTC != nil }
        var untimed = assets.filter { $0.takenUTC == nil }
        timed = Evidence.stableSorted(timed) { a, b in
            a.takenUTC! != b.takenUTC! ? a.takenUTC! < b.takenUTC! : restLess(a, b)
        }
        untimed = Evidence.stableSorted(untimed) { a, b in
            a.taken != b.taken ? a.taken < b.taken : restLess(a, b)
        }
        // Consecutive photos at one coordinate (as Python's `==`: -0.0 is 0.0, NaN is never).
        var places: [[PhotoAsset]] = []
        for a in timed {
            if let last = places.last?.last, last.lat == a.lat, last.lon == a.lon {
                places[places.count - 1].append(a)
            } else {
                places.append([a])
            }
        }
        var fast = Set<Int>(), conflict = Set<Int>()
        let burst = Int64((speeds.burstMinutes * 60 * 1e6).rounded(.toNearestOrEven))
        for (n, earlier, later) in legs(places, minKm: speeds.minLegKm, burstMicros: burst) {
            let a = places[earlier].last!, b = places[later][0]
            let km = TileMath.haversineKm(a.lat, a.lon, b.lat, b.lon)
            let hours = b.takenUTC!.seconds(since: a.takenUTC!) / 3600
            if hours <= 0 || (km >= speeds.impossibleKm && km / hours > speeds.impossibleKmh) {
                conflict.formUnion([earlier, later])
            } else if km / hours > speeds.fastKmh {
                fast.insert(n)
            }
        }
        var out: [Shot] = []
        for (n, place) in places.enumerated() {
            let kind: ShotKind = conflict.contains(n) ? .conflict : fast.contains(n) ? .fast : .ground
            out += place.map { shot($0, kind, spans, until) }
        }
        for a in untimed {
            var s = shot(a, .untimed, spans, until)
            s.use = .none
            out.append(s)
        }
        return out
    }

    /// `(lat, lon, origin, uuid)`, as Python compares them.
    private static func restLess(_ a: PhotoAsset, _ b: PhotoAsset) -> Bool {
        if a.lat != b.lat { return a.lat < b.lat }
        if a.lon != b.lon { return a.lon < b.lon }
        if a.origin != b.origin { return Evidence.codePointLess(a.origin.rawValue, b.origin.rawValue) }
        return Evidence.codePointLess(a.id, b.id)
    }

    /// `_legs`: `(place, earlier, later)` for each place and each way there is a speed.
    static func legs(_ places: [[PhotoAsset]], minKm: Double, burstMicros: Int64) -> [(Int, Int, Int)] {
        var out: [(Int, Int, Int)] = []
        for (n, here) in places.enumerated() {
            for step in [1, -1] {
                var m = n + step
                while m >= 0, m < places.count {
                    let there = places[m]
                    if TileMath.haversineKm(here[0].lat, here[0].lon, there[0].lat, there[0].lon) >= minKm {
                        out.append((n, min(n, m), max(n, m)))
                        break
                    }
                    let (t, h) = step == 1 ? (there.last!, here.last!) : (there[0], here[0])
                    if abs(t.takenUTC!.micros - h.takenUTC!.micros) > burstMicros { break }
                    m += step
                }
            }
        }
        return out
    }

    /// `_shot`
    static func shot(_ a: PhotoAsset, _ kind: ShotKind, _ spans: [Span], _ until: Day?) -> Shot {
        let late = until.map { a.date > $0 } ?? false
        let uses = Set(spans.filter { $0.covers(a.date, lat: a.lat, lon: a.lon) }.map(\.use))
        let use: ShotUse = late || uses.contains(.none) ? .none : uses.isEmpty ? .all : .airports
        return Shot(taken: a.taken, takenUTC: a.takenUTC, lat: a.lat, lon: a.lon, origin: a.origin,
                    kind: kind, use: use, late: late, id: a.id, zone: a.zone)
    }

    /// `grade_by_origin`: the shots of `origins` from `since` on, each origin graded on its
    /// own, the glasses held against the camera; and how many photos from `since` on were
    /// of another origin.
    public static func gradeByOrigin(_ assets: [PhotoAsset], spans: [Span], origins: Set<Origin>,
                                     since: Day, until: Day? = nil,
                                     speeds: ShotSpeeds = ShotSpeeds()) -> (shots: [Shot], other: Int)
    {
        let order = origins.sorted { Evidence.codePointLess($0.rawValue, $1.rawValue) }
        var mine = Dictionary(uniqueKeysWithValues: order.map { ($0, [PhotoAsset]()) })
        var camera: [PhotoAsset] = []
        var other = 0
        for a in assets {
            if a.origin == .ownCamera, a.takenUTC != nil { camera.append(a) }
            if mine[a.origin] != nil {
                mine[a.origin]!.append(a)
            } else if a.date >= since {
                other += 1
            }
        }
        camera = Evidence.stableSorted(camera) { $0.takenUTC! < $1.takenUTC! }
        let times = camera.map { $0.takenUTC! }
        var shots: [Shot] = []
        for o in order {
            for s in grade(mine[o]!, spans: spans, until: until, speeds: speeds) {
                shots.append(heldAgainst(s, camera, times, speeds.fastKmh))
            }
        }
        return (carryFrozen(shots).filter { $0.taken.day >= since }, other)
    }

    /// `_held_against`: a glasses shot `crossKm` or more from the camera photo nearest to
    /// it in time, at a speed over `fastKmh` between them, is `againstCamera`.
    static func heldAgainst(_ shot: Shot, _ camera: [PhotoAsset], _ times: [Moment], _ fastKmh: Double) -> Shot {
        guard shot.origin == .glasses, let at = shot.takenUTC, shot.kind != .againstCamera else { return shot }
        for n in nearestInTime(times, at) {
            let a = camera[n]
            let km = TileMath.haversineKm(shot.lat, shot.lon, a.lat, a.lon)
            if km < crossKm { continue }
            if tooFast(km, a.takenUTC!, at, fastKmh) {
                var s = shot
                s.kind = .againstCamera
                return s
            }
        }
        return shot
    }

    /// `nearest_in_time`: the indices of `times` (in order) nearest to `at` within
    /// `crossHours`: one, or every one as near, or none.
    public static func nearestInTime(_ times: [Moment], _ at: Moment) -> [Int] {
        let window = Int64(crossHours * 3600 * 1_000_000)
        let lo = bisectLeft(times, Moment(micros: at.micros - window))
        let hi = bisectRight(times, Moment(micros: at.micros + window))
        if lo == hi { return [] }
        let i = bisectLeft(times, at, lo, hi)
        let near = [i - 1, i].filter { lo <= $0 && $0 < hi }
        let best = near.map { abs(times[$0].micros - at.micros) }.min()!
        return (lo..<hi).filter { abs(times[$0].micros - at.micros) == best }
    }

    /// `too_fast`: over `fastKmh` between two moments, or any way at all with no time.
    public static func tooFast(_ km: Double, _ a: Moment, _ b: Moment, _ fastKmh: Double) -> Bool {
        let hours = abs(a.seconds(since: b)) / 3600
        return km > 0 && (hours == 0 || km / hours > fastKmh)
    }

    /// `carry_frozen`: a rejection of the glasses carried across the whole frozen fix.
    public static func carryFrozen(_ shots: [Shot]) -> [Shot] {
        let glasses = Evidence.stableSorted(
            shots.indices.filter { shots[$0].origin == .glasses && shots[$0].takenUTC != nil }
        ) { shots[$0].takenUTC! < shots[$1].takenUTC! }
        var out = shots
        var start = 0
        while start < glasses.count {
            var end = start + 1
            let first = shots[glasses[start]]
            while end < glasses.count, shots[glasses[end]].lat == first.lat, shots[glasses[end]].lon == first.lon {
                end += 1
            }
            let group = glasses[start..<end]
            if group.contains(where: { shots[$0].kind == .againstCamera }) {
                for n in group { out[n].kind = .againstCamera }
            }
            start = end
        }
        return out
    }

    /// `left_out`: how many of the shots are no proof, by reason, the first that holds.
    /// `against_camera` is there only when there is one, so a list made without the
    /// glasses keeps its hash.
    public static func leftOut(_ shots: [Shot]) -> [(String, Int)] {
        var counts = ["fast": 0, "conflict": 0, "span_none": 0, "span_airports": 0, "after_until": 0,
                      "no_utc": 0]
        var against = 0
        for s in shots {
            if s.takenUTC == nil { counts["no_utc"]! += 1 }
            else if s.late { counts["after_until"]! += 1 }
            else if s.use == .none { counts["span_none"]! += 1 }
            else if s.kind == .conflict { counts["conflict"]! += 1 }
            else if s.kind == .againstCamera { against += 1 }
            else if s.kind == .fast { counts["fast"]! += 1 }
            else if s.use == .airports { counts["span_airports"]! += 1 }
        }
        var out = ["fast", "conflict", "span_none", "span_airports", "after_until", "no_utc"].map { ($0, counts[$0]!) }
        if against > 0 { out.append(("against_camera", against)) }
        return out
    }

    static func bisectLeft(_ a: [Moment], _ x: Moment, _ lo: Int = 0, _ hi: Int? = nil) -> Int {
        var (lo, hi) = (lo, hi ?? a.count)
        while lo < hi {
            let mid = (lo + hi) / 2
            if a[mid] < x { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    static func bisectRight(_ a: [Moment], _ x: Moment, _ lo: Int = 0, _ hi: Int? = nil) -> Int {
        var (lo, hi) = (lo, hi ?? a.count)
        while lo < hi {
            let mid = (lo + hi) / 2
            if x < a[mid] { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}
