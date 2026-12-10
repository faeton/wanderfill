import Foundation
import WanderGeo
import WanderModel

// `plan/trips.py`: which days of photos may be shown to the owner as a stay, and which
// stays as a trip. Pure: everything is a function of its arguments, in one order whatever
// order the photos came in. The reasons are Python's words, which the page and the owner
// read; the recorded `trips` fixtures hold them to it.
//
// An observation is one photo, a run is days of photos inside one region, and nothing here
// knows an episode (one stay): only the profile and the owner do.

/// How surely a coordinate is in a region (`trips.State`).
public enum PlaceState: String, Sendable, Hashable {
    case inside, edge, nearest, nowhere, unread, stale
}

/// `trips.Place`: the region a coordinate is in, and how surely.
public struct Place: Sendable, Hashable {
    public let region: Int?
    public let state: PlaceState
    public init(_ region: Int?, _ state: PlaceState) {
        self.region = region
        self.state = state
    }
}

/// `trips.Obs`: one photo of the owner's camera, and where it is.
public struct Obs: Sendable, Hashable {
    public let shot: Shot
    public let place: Place
    public init(_ shot: Shot, _ place: Place) {
        self.shot = shot
        self.place = place
    }

    /// Whether it shows a day in its region: a ground photo of the owner's camera (or
    /// glasses), not set aside, strictly inside, by a clock that can date it.
    public var proof: Bool {
        let s = shot
        return s.kind == .ground && s.use == .all && s.takenUTC != nil
            && Origin.cameras.contains(s.origin) && place.state == .inside
            && PhotoClock.zoneFits(s.zone, lon: s.lon)
    }

    public var day: Day { shot.taken.day }
    var utc: Moment { shot.takenUTC! }
}

/// What a run's status is (`trips.Status`).
public enum RunStatus: String, Sendable, Hashable {
    case offered, held, fixed, there, home
}

/// What `group` asks of a run: a `Run`, or one a list read back (`trips.AnyRun`).
public protocol AnyRun: Sendable {
    var region: Int { get }
    var first: Day { get }
    var last: Day { get }
    var days: [Day] { get }
    var flight: [Day] { get }
    var includable: [Day] { get }
    var reasons: [String] { get }
    var status: RunStatus { get }
    var id: String { get }
    var start: Moment { get }
    var end: Moment { get }
}

/// `trips.Run`: days of photos inside one region. `days` have proof; `flight` are the
/// flight days beside them, one at each end at most; `jump` the days beside it that rest on
/// impossible jumps only, which the owner may include where `includable` says.
public struct Run: AnyRun, Hashable {
    public var region: Int
    public var first: Day
    public var last: Day
    public var days: [Day]
    public var silent: [Day]
    public var shots: [Obs]
    public var reasons: [String]
    public var flags: [String]
    public var status: RunStatus
    public var flight: [Day] = []
    /// For each flight day: photos at speed, and photos beside an impossible jump.
    public var flightPhotos: [[Int]] = []
    public var jump: [Day] = []
    public var jumpPhotos: [Int] = []
    public var includable: [Day] = []

    public init(region: Int, first: Day, last: Day, days: [Day], silent: [Day], shots: [Obs],
                reasons: [String], flags: [String], status: RunStatus, flight: [Day] = [],
                flightPhotos: [[Int]] = [], jump: [Day] = [], jumpPhotos: [Int] = [],
                includable: [Day] = []) {
        self.region = region
        self.first = first
        self.last = last
        self.days = days
        self.silent = silent
        self.shots = shots
        self.reasons = reasons
        self.flags = flags
        self.status = status
        self.flight = flight
        self.flightPhotos = flightPhotos
        self.jump = jump
        self.jumpPhotos = jumpPhotos
        self.includable = includable
    }

    public var id: String { "\(region):\(first):\(last)" }
    /// The first proof, in UTC.
    public var start: Moment { shots[0].utc }
    /// The last proof, in UTC.
    public var end: Moment { shots[shots.count - 1].utc }
}

/// `trips.Home`: a region the owner said was home from `first` to `last`. Only the owner
/// gives these: never photos, never settings.
public struct Home: Sendable, Hashable {
    public let region: Int
    public let first: Day?
    public let last: Day?
    public init(region: Int, first: Day? = nil, last: Day? = nil) {
        self.region = region
        self.first = first
        self.last = last
    }

    /// Every day with proof of the run is in it.
    public func holds(_ run: some AnyRun) -> Bool {
        run.region == region && (first.map { run.days[0] >= $0 } ?? true)
            && (last.map { run.days[run.days.count - 1] <= $0 } ?? true)
    }

    public func touches(_ run: some AnyRun) -> Bool {
        run.region == region && (first.map { run.last >= $0 } ?? true) && (last.map { run.first <= $0 } ?? true)
    }

    public var text: String {
        "region \(region), from \(first.map { "\($0)" } ?? "any day") to \(last.map { "\($0)" } ?? "any day")"
    }
}

/// A day-level row of a track and its region, or `nil` where it was not placed in one.
public struct TrackRow: Sendable, Hashable {
    public let day: Day
    public let region: Int?
    public init(_ day: Day, _ region: Int?) {
        self.day = day
        self.region = region
    }
}

/// `trips.Boundary`: the place between two runs next to each other in time order.
public struct Boundary: Sendable, Hashable {
    public let before: String
    public let after: String
    /// Why a new trip may start here: each has to be answered.
    public let suggestions: [String]
    /// A new trip starts here whatever is answered.
    public let forced: Bool
    public init(before: String, after: String, suggestions: [String], forced: Bool) {
        self.before = before
        self.after = after
        self.suggestions = suggestions
        self.forced = forced
    }

    public var id: String { "\(before)|\(after)" }
}

/// `trips.TripRow`: one region of a trip, with its quality and, for a held run, the
/// owner's own words. `first` and `last` are the run's, as the owner left them.
public struct TripRow: Sendable {
    public let run: any AnyRun
    public let quality: Int
    public let words: String
    public let first: Day
    public let last: Day
}

/// `trips.TripDraft`: a trip to plan, dated by its rows. `members` are the ids of every run
/// of the stretch it was made from.
public struct TripDraft: Sendable {
    public let rows: [TripRow]
    public let dateFrom: Day
    public let dateTo: Day
    public let members: [String]
}

/// `trips.NotMade`: runs that make no trip, and why not.
public struct NotMade: Sendable, Hashable {
    public let runs: [String]
    public let reasons: [String]
}

/// `trips.SweepRow`: one line of the gap table.
public struct SweepRow: Sendable, Hashable {
    public let gapDays: Int
    public let runs: Int
    public let suggested: Int
    public let held: Int
}

/// `trips.py` refusing what it was given (`PlanInvalid`), or a `ValueError`.
public struct TripsError: Error, Sendable, Equatable, CustomStringConvertible {
    public let type: String
    public let message: String
    public var description: String { message }
    static func invalid(_ m: String) -> TripsError { TripsError(type: "PlanInvalid", message: m) }
}

public enum Trips {
    public static let gapDays = 2
    public static let sweepGaps = [1, 2, 3, 5]
    /// Of the region tiles.
    public static let zoom = 10
    static let mapEnds = 85.05

    /// Words of the owner's release a run whose reasons are all of these kinds.
    public static let releasedByWords: Set<String> = ["open", "brief", "layover?", "undated"]
    public static let neverReleased: Set<String> = ["overlap", "continuation", "not read", "stale map",
                                                    "across", "clock", "not judged"]
    public static let home = "home: you said this region is home"
    public static let homeCut = "home: one of them is home, so a trip ends or starts here"
    public static let homePart = "home part"

    static let aroundKm = 0.1
    static let kmPerDegree = TileMath.haversineKm(0.0, 0.0, 1.0, 0.0)
    static let brief: Int64 = 15 * 60 * 1_000_000
    static let layover: Int64 = 24 * 3600 * 1_000_000
    static let fastNear: Int64 = 6 * 3600 * 1_000_000
    static let clocksApart = 12 * 3600
    static let night: Int64 = 2 * 3600 * 1_000_000
    static let undatedNamed = 3

    /// The kind of a reason, a flag or a suggestion: up to the first colon.
    public static func kindOf(_ text: String) -> String {
        if let colon = text.firstIndex(of: ":") { return String(text[..<colon]) }
        return text
    }

    // MARK: where a photo is

    /// `place`: where a raw coordinate is. Only a point inside a polygon of the live tiles
    /// is asked about further: eight points a hundred metres around it must each be in the
    /// same region or in none.
    public static func place<E: Error>(
        _ resolve: (Double, Double) async throws(E) -> Resolution, lat: Double, lon: Double
    ) async throws(E) -> Place {
        let here = try await resolve(lat, lon)
        if here.unread { return Place(nil, .unread) }
        if here.stale { return Place(nil, .stale) }
        guard let region = here.region else { return Place(nil, .nowhere) }
        if here.method != .tileInterior { return Place(region, .nearest) }
        for (y, x) in around(lat, lon) {
            let r = try await resolve(y, x)
            if r.unread || r.stale || (r.region != nil && r.region != region) { return Place(region, .edge) }
        }
        return Place(region, .inside)
    }

    /// `_around`: eight points on the sphere a hundred metres away, as vectors.
    public static func around(_ lat: Double, _ lon: Double) -> [(Double, Double)] {
        func rad(_ d: Double) -> Double { d * .pi / 180 }
        func deg(_ r: Double) -> Double { r * 180 / .pi }
        let far = rad(aroundKm / kmPerDegree), y = rad(lat), x = rad(lon)
        let here = (cos(y) * cos(x), cos(y) * sin(x), sin(y))
        let north = (-sin(y) * cos(x), -sin(y) * sin(x), cos(y))
        let east = (-sin(x), cos(x), 0.0)
        return (0..<8).map { step in
            let turn = rad(Double(45 * step))
            func axis(_ h: Double, _ n: Double, _ e: Double) -> Double {
                cos(far) * h + sin(far) * (cos(turn) * n + sin(turn) * e)
            }
            let a = axis(here.0, north.0, east.0), b = axis(here.1, north.1, east.1)
            let c = axis(here.2, north.2, east.2)
            return (deg(atan2(c, hypot(a, b))), deg(atan2(b, a)))
        }
    }

    /// `region_resolver`: nothing is asked where the map ends.
    public static func regionResolver<E: Error>(
        _ fromTiles: @escaping (Double, Double) async throws(E) -> Resolution
    ) -> (Double, Double) async throws(E) -> Resolution {
        { (lat, lon) async throws(E) -> Resolution in
            if abs(lat) > mapEnds { return Resolution(lat: lat, lon: lon, region: nil, method: .unresolved) }
            return try await fromTiles(lat, lon)
        }
    }

    /// `observe`: every shot with its place, in the order they came in; each raw coordinate
    /// placed once, in the order of the tiles.
    public static func observe<E: Error>(
        _ shots: [Shot], _ resolve: (Double, Double) async throws(E) -> Resolution,
        progress: ((Int, Int) -> Void)? = nil
    ) async throws(E) -> [Obs] {
        typealias At = Coordinate
        var unique: [At] = []
        var seen = Set<At>()
        for s in shots where seen.insert(At(lat: s.lat, lon: s.lon)).inserted { unique.append(At(lat: s.lat, lon: s.lon)) }
        let todo = unique.map { at -> (Int, Int, At) in
            let t = TileMath.tile(lat: max(-mapEnds, min(mapEnds, at.lat)), lon: at.lon, z: zoom)
            return (t.x, t.y, at)
        }.sorted { a, b in
            (a.0, a.1, a.2.lat, a.2.lon) < (b.0, b.1, b.2.lat, b.2.lon)
        }
        var places: [At: Place] = [:]
        for (n, (_, _, at)) in todo.enumerated() {
            places[at] = try await place(resolve, lat: at.lat, lon: at.lon)
            progress?(n + 1, todo.count)
        }
        return shots.map { Obs($0, places[At(lat: $0.lat, lon: $0.lon)]!) }
    }

    /// `against_camera_in`: the glasses held against the camera by region too. Of the
    /// owner's camera photos strictly inside a region, the nearest in time within the hour
    /// (any of them, if two are as near) is asked: in another region, at over `fastKmh` or
    /// at the same moment, it makes the glasses shot `againstCamera`. Carried across the
    /// frozen fix. The order is kept.
    public static func againstCameraIn(_ obs: [Obs], fastKmh: Double) -> [Obs] {
        let camera = Evidence.stableSorted(obs.filter {
            $0.shot.origin == .ownCamera && $0.shot.takenUTC != nil && $0.place.state == .inside
        }, by: utcLess)
        let times = camera.map(\.utc)
        var shots: [Shot] = []
        for o in obs {
            var s = o.shot
            if s.origin == .glasses, let at = s.takenUTC, o.place.region != nil, s.kind != .againstCamera {
                for n in Shots.nearestInTime(times, at) {
                    let c = camera[n]
                    if c.place.region != o.place.region,
                       Shots.tooFast(TileMath.haversineKm(s.lat, s.lon, c.shot.lat, c.shot.lon), at, c.utc, fastKmh)
                    {
                        s.kind = .againstCamera
                        break
                    }
                }
            }
            shots.append(s)
        }
        return zip(obs, Shots.carryFrozen(shots)).map { Obs($1, $0.place) }
    }

    static func own(_ obs: [Obs]) -> [Obs] { obs.filter { Origin.cameras.contains($0.shot.origin) } }

    /// `_utc`: `(taken_utc, lat, lon, uuid)`.
    static func utcLess(_ a: Obs, _ b: Obs) -> Bool {
        let (x, y) = (a.shot, b.shot)
        if x.takenUTC! != y.takenUTC! { return x.takenUTC! < y.takenUTC! }
        if x.lat != y.lat { return x.lat < y.lat }
        if x.lon != y.lon { return x.lon < y.lon }
        return Evidence.codePointLess(x.id, y.id)
    }

    /// `_in_order`: by start, end and id.
    static func inOrder<R: AnyRun>(_ runs: [R]) -> [R] {
        Evidence.stableSorted(runs) { a, b in
            if a.start != b.start { return a.start < b.start }
            if a.end != b.end { return a.end < b.end }
            return Evidence.codePointLess(a.id, b.id)
        }
    }

    static func inOrderAny(_ runs: [any AnyRun]) -> [any AnyRun] {
        Evidence.stableSorted(runs) { a, b in
            if a.start != b.start { return a.start < b.start }
            if a.end != b.end { return a.end < b.end }
            return Evidence.codePointLess(a.id, b.id)
        }
    }

    // MARK: runs

    /// `find_runs`: the runs of every region, in time order, not judged. Two proof days of
    /// one region join when each day between is compatible or silent, with at most
    /// `gapDays` - 1 silent days in a row.
    public static func findRuns(_ obs: [Obs], gapDays: Int = gapDays, track: [TrackRow] = [],
                                flightDays: Bool = true, unplaced: [Day] = []) throws(TripsError) -> [Run]
    {
        guard gapDays >= 1 else {
            throw TripsError(type: "ValueError",
                             message: "gap_days=\(gapDays) is not a whole number of days of 1 or more")
        }
        let obs = own(obs)
        var only: [Day: Fit] = [:]  // the one region of a day's photos, or none
        var proof: [Int: [Day: [Obs]]] = [:]
        for o in obs {
            let fit = Fit(region: o.shot.kind == .ground && o.shot.use == .all ? o.place.region : nil)
            if let was = only[o.day] {
                if was != fit { only[o.day] = Fit(region: nil) }
            } else {
                only[o.day] = fit
            }
            if o.proof { proof[o.place.region!, default: [:]][o.day, default: []].append(o) }
        }
        for day in unplaced where only[day] == nil { only[day] = Fit(region: nil) }
        var rows: [Day: Set<Int?>] = [:]
        for r in track { rows[r.day, default: []].insert(r.region) }

        func isSilent(_ region: Int, _ day: Day) -> Bool {
            only[day] == nil && (rows[day] ?? [region]) == [region]
        }

        func between(_ region: Int, _ a: Day, _ b: Day) -> [Day]? {
            var silent: [Day] = []
            var inARow = 0
            let span = b.days(since: a)
            if span <= 1 { return silent }
            for n in 1..<span {
                let day = a.adding(days: n)
                if let f = only[day], f.region == region {
                    inARow = 0
                } else if !isSilent(region, day) {
                    return nil
                } else {
                    silent.append(day)
                    inARow += 1
                    if inARow >= gapDays { return nil }
                }
            }
            return silent
        }

        var out: [Run] = []
        for (region, byDay) in proof {
            let days = byDay.keys.sorted()
            var stretches: [([Day], [Day])] = [([days[0]], [])]
            for (a, b) in zip(days, days.dropFirst()) {
                let joins = between(region, a, b)
                if joins == nil { stretches.append(([], [])) }
                stretches[stretches.count - 1].1 += joins ?? []
                stretches[stretches.count - 1].0.append(b)
            }
            for (stretch, silent) in stretches {
                let shots = Evidence.stableSorted(stretch.flatMap { byDay[$0]! }, by: utcLess)
                out.append(Run(region: region, first: stretch[0], last: stretch[stretch.count - 1], days: stretch,
                               silent: silent, shots: shots, reasons: ["not judged"], flags: [], status: .fixed))
            }
        }
        return inOrder(flightDays ? withFlightDays(out, obs, isSilent, gapDays) : out)
    }

    struct Fit: Hashable { let region: Int? }

    /// `_with_flight_days`: the runs with the day of flight beside them, one local day at
    /// either end. With a photo at speed it is a flight day and the run has it; with jumps
    /// only it is a day of `jump`, which the run has only if the owner says so.
    static func withFlightDays(_ runs: [Run], _ obs: [Obs], _ isSilent: (Int, Day) -> Bool,
                               _ gapDays: Int) -> [Run]
    {
        let ix = TripIndex(obs)
        struct Key: Hashable { let region: Int, day: Day }
        var inFlight: [Key: [Obs]] = [:]
        for o in obs {
            let s = o.shot
            if s.kind == .fast || s.kind == .conflict, s.use == .all, s.takenUTC != nil,
               o.place.state == .inside, PhotoClock.zoneFits(s.zone, lon: s.lon)
            {
                inFlight[Key(region: o.place.region!, day: o.day), default: []].append(o)
            }
        }
        func beside(_ run: Run, _ step: Int) -> (Day, [Obs])? {
            var day = step > 0 ? run.last : run.first
            for _ in 0..<gapDays {
                day = day.adding(days: step)
                if let photos = inFlight[Key(region: run.region, day: day)], !photos.isEmpty {
                    let straight = photos.filter { ix.straight(run, $0, step) }
                    return straight.isEmpty ? nil : (day, straight)
                }
                if !isSilent(run.region, day) { return nil }
            }
            return nil
        }
        var found: [(Int, (Day, [Obs]))] = []
        for (n, run) in runs.enumerated() {
            for step in [-1, 1] {
                if let hit = beside(run, step) { found.append((n, hit)) }
            }
        }
        var claims: [Key: Int] = [:]
        for (n, (day, _)) in found { claims[Key(region: runs[n].region, day: day), default: 0] += 1 }
        var spans: [Int: [Run]] = [:]
        for run in runs { spans[run.region, default: []].append(run) }
        var mine: [Int: [(Day, [Obs])]] = [:]
        for (n, (day, photos)) in found {
            let region = runs[n].region
            if claims[Key(region: region, day: day)] == 1,
               !(spans[region] ?? []).contains(where: { $0.first <= day && day <= $0.last })
            {
                mine[n, default: []].append((day, photos))
            }
        }
        return runs.enumerated().map { n, run in mine[n].map { widened(run, $0) } ?? run }
    }

    static func widened(_ run: Run, _ beside: [(Day, [Obs])]) -> Run {
        let counts = beside.map { day, photos in
            (day, photos.filter { $0.shot.kind == .fast }.count, photos.filter { $0.shot.kind == .conflict }.count)
        }
        let flight = counts.filter { $0.1 > 0 }
        let jump = counts.filter { $0.1 == 0 }
        var wide = reaching(run, flight.map(\.0))
        wide.flight = flight.map(\.0)
        wide.flightPhotos = flight.map { [$0.1, $0.2] }
        wide.jump = jump.map(\.0)
        wide.jumpPhotos = jump.map(\.2)
        return wide
    }

    /// `_reaching`: the run from the first to the last of its own days and these.
    static func reaching(_ run: Run, _ days: [Day]) -> Run {
        let first = ([run.first] + days).min()!, last = ([run.last] + days).max()!
        var silent = Set(run.silent)
        for (a, b) in [(first, run.first), (run.last, last)] {
            let span = b.days(since: a)
            if span > 1 { for n in 1..<span { silent.insert(a.adding(days: n)) } }
        }
        var out = run
        out.first = first
        out.last = last
        out.silent = silent.sorted()
        return out
    }

    // MARK: a run against the visits that are there

    static let dayMin = Day(ordinal: 1)
    static let dayMax = Day(ordinal: 3_652_059)

    /// `_ends`: the first and the last day that one end of a visit can be.
    static func ends(_ when: VisitEnd) -> (Day, Day) {
        switch when {
        case .absent: return (dayMin, dayMax)
        case .year(let y): return (Day(y, 1, 1), Day(y, 12, 31))
        case .day(let d): return (d, d)
        }
    }

    /// `_Dates`: the days a visit can have, and those it must have.
    struct Dates {
        let lo: Day, hi: Day
        let sure: (Day, Day)?

        init(_ v: Visit) {
            var (a, b) = Trips.ends(v.from)
            var (c, d) = Trips.ends(v.to)
            if a == b && c == d {
                let (lo, hi) = (min(a, c), max(a, c))
                (self.lo, self.hi, sure) = (lo, hi, (lo, hi))
                return
            }
            if a > d {  // the wrong way round, so all that is between is taken for its own
                (lo, hi, sure) = (c, b, (d, a))
                return
            }
            (b, c) = (min(b, d), max(c, a))
            (lo, hi, sure) = (a, d, b <= c ? (b, c) : nil)
            _ = d
        }
    }

    /// `_said`: a visit as a reason names it.
    static func said(_ v: Visit) -> String {
        let (a, b) = (v.from.iso ?? "no date", v.to.iso ?? "no date")
        if a == "no date" && b == "no date" { return "visit \(v.id.raw), with no dates" }
        return "visit \(v.id.raw), \(a) to \(b)"
    }

    /// `_midnight`: when `day` began, by the clock of this photo.
    static func midnight(_ day: Day, _ o: Obs) -> Moment {
        Moment(day).adding(seconds: -(o.shot.zone ?? 0))
    }

    /// `_apart`: whether a photo shows that the owner left between a visit and the run.
    static func apart(_ ix: TripIndex, _ run: Run, _ dates: Dates) -> Bool {
        if dates.hi < run.first {
            let over = Moment(micros: midnight(dates.hi.adding(days: 1), run.shots[0]).micros + night)
            let i = Shots.bisectLeft(ix.utcs, over), j = Shots.bisectLeft(ix.utcs, run.start)
            return ix.elsewhere(run.region, i, j).contains { dates.hi < $0.day && $0.day <= run.first }
        }
        let begun = Moment(micros: midnight(dates.lo, run.shots[run.shots.count - 1]).micros - night)
        let i = Shots.bisectRight(ix.utcs, run.end), j = Shots.bisectRight(ix.utcs, begun)
        return ix.elsewhere(run.region, i, j).contains { run.last <= $0.day && $0.day < dates.lo }
    }

    /// `_against_visit`: the reason one row of the region's visits gives, or none.
    static func againstVisit(_ ix: TripIndex, _ run: Run, _ v: Visit) -> String? {
        let dates = Dates(v)
        if v.from == .day(run.first) && v.to == .day(run.last) { return "there: \(said(v))" }
        if let sure = dates.sure, sure.0 <= run.last, run.first <= sure.1 {
            return "overlap: shares a day with \(said(v))"
        }
        if dates.lo <= run.last && run.first <= dates.hi { return "undated: may be \(said(v))" }
        if !apart(ix, run, dates) {
            return "continuation: no photo shows that you left between it and \(said(v))"
        }
        return nil
    }

    /// `_against_visits`: the reasons of all the region's visits, as few as say the same.
    static func againstVisits(_ ix: TripIndex, _ run: Run, _ visits: [Visit]) -> [String] {
        var byKind: [String: [(Visit, String)]] = [:]
        for v in visits {
            if let why = againstVisit(ix, run, v) { byKind[kindOf(why), default: []].append((v, why)) }
        }
        if let there = byKind["there"], !there.isEmpty { return there.map(\.1) }
        var out = (byKind["overlap"] ?? []).map(\.1)
        let undated = Evidence.stableSorted(byKind["undated"] ?? []) { $0.0.id.raw < $1.0.id.raw }
        out += undated.prefix(undatedNamed).map(\.1)
        let more = undated.count - undatedNamed
        if more > 0 { out.append("undated: and \(more) more visit\(more > 1 ? "s" : "") with no full dates") }
        var before: [(Int, Int, String)] = [], after: [(Int, Int, String)] = []
        for (v, why) in byKind["continuation"] ?? [] {
            let dates = Dates(v)
            if dates.hi < run.first {
                before.append((run.first.days(since: dates.hi), v.id.raw, why))
            } else {
                after.append((dates.lo.days(since: run.last), v.id.raw, why))
            }
        }
        for side in [before, after] where !side.isEmpty {
            out.append(side.min { a, b in
                a.0 != b.0 ? a.0 < b.0 : a.1 != b.1 ? a.1 < b.1 : Evidence.codePointLess(a.2, b.2)
            }!.2)
        }
        return out
    }

    // MARK: judging

    static func touches(_ run: Run, _ since: Day?, _ until: Day?) -> Bool {
        (since.map { run.last >= $0 } ?? true) && (until.map { run.first <= $0 } ?? true)
    }

    /// `regions_to_read`: the regions whose visits `judge` and `sweep` need, at each gap.
    public static func regionsToRead(_ obs: [Obs], since: Day?, until: Day?, track: [TrackRow] = [],
                                     gaps: [Int] = sweepGaps, flightDays: Bool = true,
                                     unplaced: [Day] = []) throws(TripsError) -> Set<Int>
    {
        var out = Set<Int>()
        for gap in gaps {
            for r in try findRuns(obs, gapDays: gap, track: track, flightDays: flightDays, unplaced: unplaced)
            where touches(r, since, until) {
                out.insert(r.region)
            }
        }
        return out
    }

    /// `evidence_grade`: the grade `evidence` gives the run's proof. A photo not in
    /// `assets` adds nothing.
    public static func evidenceGrade(_ run: Run, _ assets: [String: PhotoAsset]) -> EvidenceGrade {
        Evidence.grade(run.shots.compactMap { o in assets[o.shot.id].map { EvidenceShot($0, region: run.region) } })
    }

    /// `status_of`
    public static func statusOf(_ reasons: [String]) -> RunStatus {
        let found = Set(reasons.map(kindOf))
        if found.contains("home") { return .home }
        if found.contains("there") { return .there }
        if found.isEmpty { return .offered }
        return found.isSubset(of: releasedByWords) ? .held : .fixed
    }

    /// `judge`: the runs that touch `since` to `until`, with reasons, flags and status.
    /// `visits` has every row of every region that comes back; a region that is absent is
    /// one whose list was not read, and is refused.
    public static func judge(_ runs: [Run], _ obs: [Obs], visits: [Int: [Visit]], since: Day?, until: Day?,
                             track: [TrackRow] = [], assets: [String: PhotoAsset]? = nil,
                             home: [Home] = []) throws(TripsError) -> [Run]
    {
        let runs = inOrder(runs)
        let chosen = runs.filter { touches($0, since, until) }
        let unread = Set(chosen.map(\.region)).subtracting(visits.keys).sorted()
        if !unread.isEmpty {
            throw .invalid("no list of visits for region " + unread.map(String.init).joined(separator: ", ")
                + "; read it first, for a list that was not read is not an empty one")
        }
        let ix = TripIndex(obs)
        var rows: [Day: Set<Int?>] = [:]
        for r in track { rows[r.day, default: []].insert(r.region) }
        var halfOf: [String: [Run]] = [:]
        var byRegion: [Int: [Run]] = [:]
        for r in runs { byRegion[r.region, default: []].append(r) }
        for same in byRegion.values {
            let ordered = Evidence.stableSorted(same) { $0.first < $1.first }
            for (a, b) in zip(ordered, ordered.dropFirst()) where !ix.leftBetween(a, b) {
                halfOf[a.id, default: []].append(b)
                halfOf[b.id, default: []].append(a)
            }
        }
        func reasonsOf(_ wide: Run, _ halves: [Run]) -> [String] {
            var reasons = againstVisits(ix, wide, visits[wide.region]!)
            if !reasons.map(kindOf).contains("there") {
                reasons += halves.map { "continuation: no photo shows that you left between it and run \($0.id)" }
                reasons += ownReasons(ix, wide, since, until)
            }
            return reasons
        }
        let assets = assets ?? [:]
        var out: [Run] = []
        for run in chosen {
            if home.contains(where: { $0.holds(run) }) {
                var r = run
                r.reasons = [Self.home]
                r.status = .home
                r.includable = []
                r.flags = flags(ix, run, rows, assets)
                out.append(r)
                continue
            }
            let halves = halfOf[run.id] ?? []
            var reasons = reasonsOf(run, halves)
            var wider: [([Day], [String])] = []
            if !run.jump.isEmpty {
                for n in 1...run.jump.count {
                    for days in combinations(run.jump, n) { wider.append((days, reasonsOf(reaching(run, days), halves))) }
                }
            }
            if !reasons.map(kindOf).contains("there") {
                var written: [String] = []
                for (_, said) in wider { for s in said where kindOf(s) == "there" && !written.contains(s) { written.append(s) } }
                if !written.isEmpty { reasons = written }
            }
            let status = statusOf(reasons)
            let mine = Set(reasons)
            let refused = Set(wider.filter { !Set($0.1).isSubset(of: mine) }.flatMap(\.0))
            let free = (status == .offered || status == .held) && !shares(run, byRegion[run.region]!)
            var r = run
            r.reasons = reasons
            r.status = status
            r.flags = flags(ix, run, rows, assets) + (home.contains { $0.touches(run) } ? [homePart] : [])
            r.includable = run.jump.filter { free && !refused.contains($0) }
            out.append(r)
        }
        return out
    }

    /// `itertools.combinations`, in its order.
    static func combinations<T>(_ items: [T], _ k: Int) -> [[T]] {
        guard k <= items.count else { return [] }
        var out: [[T]] = []
        var idx = Array(0..<k)
        while true {
            out.append(idx.map { items[$0] })
            var i = k - 1
            while i >= 0 && idx[i] == i + items.count - k { i -= 1 }
            if i < 0 { return out }
            idx[i] += 1
            for j in (i + 1)..<k { idx[j] = idx[j - 1] + 1 }
        }
    }

    /// `_shares`: whether a run, with its days of jump, can have a day of another of its region.
    static func shares(_ run: Run, _ same: [Run]) -> Bool {
        let far = reaching(run, run.jump)
        return same.contains { r in
            guard r.id != run.id else { return false }
            let o = reaching(r, r.jump)
            return o.first <= far.last && far.first <= o.last
        }
    }

    /// `_own_reasons`: what holds a run whatever the profile says.
    static func ownReasons(_ ix: TripIndex, _ run: Run, _ since: Day?, _ until: Day?) -> [String] {
        var out: [String] = []
        if let since, run.first < since { out.append("across: it starts before --since \(since)") }
        if let until, run.last > until { out.append("across: it ends after --until \(until)") }
        if !ix.finished(run) { out.append("open: no photo on a later day shows you in another region") }
        let took = run.end.micros - run.start.micros
        if run.shots.count == 1 {
            out.append("brief: one photo")
        } else if took <= brief {
            out.append("brief: every photo is within 15 minutes")
        } else if Set(run.shots.map { Evidence.CoordPair($0.shot.lat, $0.shot.lon) }).count == 1 {
            out.append("brief: every photo has one and the same coordinate")
        }
        if took < layover,
           ix.fastWithin(Moment(micros: run.start.micros - fastNear), run.start),
           ix.fastWithin(run.end, Moment(micros: run.end.micros + fastNear))
        {
            out.append("layover?: under 24 hours, with a fast photo before it and after it")
        }
        let span = run.last.days(since: run.first)
        let near = Set((-1...(span + 1)).map { run.first.adding(days: $0) })
        let unread = near.intersection(ix.unread).sorted()
        if !unread.isEmpty { out.append("not read: a map tile on " + unread.map { "\($0)" }.joined(separator: ", ")) }
        let stale = near.intersection(ix.stale).sorted()
        if !stale.isEmpty {
            out.append("stale map: a region not in the catalogue on " + stale.map { "\($0)" }.joined(separator: ", "))
        }
        let zones = run.shots.map { $0.shot.zone ?? 0 }
        if zones.max()! - zones.min()! > clocksApart {
            out.append("clock: its photos have two clocks over 12 hours apart")
        }
        return out
    }

    /// `_flags`: what the owner should see and holds nothing.
    static func flags(_ ix: TripIndex, _ run: Run, _ rows: [Day: Set<Int?>], _ assets: [String: PhotoAsset]) -> [String] {
        var out: [String] = []
        let days = (0...run.last.days(since: run.first)).map { run.first.adding(days: $0) }
        if days.contains(where: { ix.conflict.contains(DayRegion(day: $0, region: run.region)) }) { out.append("conflict") }
        if days.contains(where: { ix.against.contains(DayRegion(day: $0, region: run.region)) }) {
            out.append("against camera")
        }
        let grade = evidenceGrade(run, assets)
        if grade == .thin || grade == .none { out.append("evidence thin") }
        if ix.fastWithin(Moment(micros: run.start.micros - fastNear), Moment(micros: run.end.micros + fastNear)) {
            out.append("fast near")
        }
        var other: [(Day, Int?)] = []
        for d in days {
            // `sorted(..., key=str)`: "None" after every number's digits.
            let here = (rows[d] ?? []).sorted { a, b in
                Evidence.codePointLess(a.map(String.init) ?? "None", b.map(String.init) ?? "None")
            }
            for r in here where r != run.region && (r == nil || !ix.seen.contains(DayRegion(day: d, region: r))) {
                other.append((d, r))
            }
        }
        if !other.isEmpty {
            out.append("track: " + other.map { d, r in "\(d) in \(r.map { "region \($0)" } ?? "no known region")" }
                .joined(separator: ", "))
        }
        return out
    }

    // MARK: between two runs

    static func cutsItselfOff(_ run: any AnyRun) -> Bool { onProfile(run) || run.status == .home }

    static func onProfile(_ run: any AnyRun) -> Bool {
        run.status == .there || run.reasons.map(kindOf).contains("overlap")
    }

    /// `boundaries`: one between every two of the judged runs, in time order, with what
    /// suggests a cut there and whether one is forced.
    public static func boundaries(_ runs: [Run], gapDays: Int, obs: [Obs], fastKmh: Double? = nil) -> [Boundary] {
        let fastKmh = fastKmh ?? ShotSpeeds().fastKmh
        let moving = own(obs).filter { ($0.shot.kind == .fast || $0.shot.kind == .conflict) && $0.shot.takenUTC != nil }
            .map(\.utc).sorted()
        var out: [Boundary] = []
        let ordered = inOrder(runs)
        for (a, b) in zip(ordered, ordered.dropFirst()) {
            let times = a.shots.map(\.utc)
            let leave = a.shots[max(0, Shots.bisectRight(times, b.start) - 1)].shot
            let arrive = b.shots[0].shot
            var why: [String] = []
            if Shots.bisectLeft(moving, leave.takenUTC!) < Shots.bisectRight(moving, arrive.takenUTC!) {
                why.append("fast: a photo between them was taken at speed")
            } else if speed(leave, arrive) > fastKmh {
                why.append("fast: over \(general(fastKmh)) km/h from one to the other")
            }
            if b.first.days(since: a.last) > gapDays { why.append("gap: nothing from \(a.last) to \(b.first)") }
            let forced = cutsItselfOff(a) || cutsItselfOff(b)
            if onProfile(a) || onProfile(b) { why.append("profile: one of them is on the profile already") }
            if a.status == .home || b.status == .home { why.append(homeCut) }
            out.append(Boundary(before: a.id, after: b.id, suggestions: why, forced: forced))
        }
        return out
    }

    static func speed(_ a: Shot, _ b: Shot) -> Double {
        let km = TileMath.haversineKm(a.lat, a.lon, b.lat, b.lon)
        let hours = b.takenUTC!.seconds(since: a.takenUTC!) / 3600
        return hours > 0 ? km / hours : km != 0 ? .infinity : 0
    }

    // MARK: from answers to trips

    static let qualities: Set<String> = ["1", "2", "3", "4", "5", "6"]
    /// The answer that is a transit, and the reasons it answers by itself.
    public static let one = "1"
    static let shortOnly: Set<String> = ["brief", "layover?"]

    /// `SAYS_NOTHING`: characters that show nothing, written down so the page and this
    /// read words alike whatever Unicode the runtime knows.
    public static let saysNothing: [ClosedRange<UInt32>] = [
        0x0000...0x0020, 0x007F...0x00A0, 0x00AD...0x00AD, 0x034F...0x034F, 0x0600...0x0605,
        0x061C...0x061C, 0x06DD...0x06DD, 0x070F...0x070F, 0x0890...0x0891, 0x08E2...0x08E2,
        0x115F...0x1160, 0x1680...0x1680, 0x17B4...0x17B5, 0x180B...0x180F, 0x2000...0x200F,
        0x2028...0x202F, 0x205F...0x206F, 0x2800...0x2800, 0x3000...0x3000, 0x3164...0x3164,
        0xD800...0xF8FF, 0xFE00...0xFE0F, 0xFEFF...0xFEFF, 0xFFA0...0xFFA0, 0xFFF0...0xFFFB,
        0xFFFE...0xFFFF, 0x110BD...0x110BD, 0x110CD...0x110CD, 0x13430...0x1343F,
        0x1BCA0...0x1BCA3, 0x1D173...0x1D17A, 0xE0000...0x10FFFF,
    ]

    /// `_says`: some character shows something.
    public static func says(_ text: JSONString) -> Bool {
        text.codePointArray.contains { c in !saysNothing.contains { $0.contains(c) } }
    }

    /// `_some_of`: some of these days, in order, each of them once, and not none.
    static func someOf(_ said: JSONValue?, _ days: [Day]) -> Bool {
        guard case .array(let list)? = said, !list.isEmpty else { return false }
        let known = days.map { JSONValue.string(JSONString("\($0)")) }
        let kept = known.filter { k in list.contains { Py.eq($0, k) } }
        return kept.count == list.count && zip(kept, list).allSatisfy { Py.eq($0, $1) }
    }

    static func oneWillDo(_ run: any AnyRun) -> Bool { Set(run.reasons.map(kindOf)).isSubset(of: shortOnly) }

    /// `x in list`, as Python compares.
    static func listed(_ value: String, _ list: JSONValue?) -> Bool {
        guard case .array(let items)? = list else { return false }
        return items.contains { Py.eq($0, .string(JSONString(value))) }
    }

    /// `_row`: without a flight day the owner left out, with a day beside a jump they included.
    static func row(_ run: any AnyRun, _ quality: Int, _ answer: JSONObject) -> TripRow {
        let out = answer["out"], within = answer["in"]
        let kept = run.days + run.flight.filter { !listed("\($0)", out) } + run.includable.filter { listed("\($0)", within) }
        var words = ""
        if case .string(let w)? = answer["words"] { words = Py.text(w) }
        return TripRow(run: run, quality: quality, words: words, first: kept.min()!, last: kept.max()!)
    }

    /// `_check`: nothing in the answers that the page could not have written.
    static func check(_ runs: [any AnyRun], _ bounds: [Boundary], _ answers: JSONObject) throws(TripsError) {
        let pairs = zip(runs, runs.dropFirst()).map { "\($0.id)\u{0}\($1.id)" }
        if pairs != bounds.map({ "\($0.before)\u{0}\($0.after)" }) {
            throw .invalid("these are not the boundaries of these runs")
        }
        var known: [String: any AnyRun] = [:]
        for r in runs { known[r.id] = r }
        for e in try entries(answers, "runs") {
            let key = Py.text(e.key)
            guard let run = known[key] else { throw .invalid("runs: \(Py.r(.string(e.key))) is not on this list") }
            guard case .object(let row) = e.value else {
                throw TripsError(type: "AttributeError", message: "'\(Py.typeName(e.value))' object has no attribute 'get'")
            }
            let a = row["a"] ?? .null
            let words = row["words"] ?? .string(JSONString(""))
            let status = run.status
            let isNoOrAsk = Py.eq(a, str("no")) || Py.eq(a, str("?"))
            if a != .null && !isNoOrAsk {
                guard case .string(let s) = a, qualities.contains(Py.text(s)) else {
                    throw .invalid("runs: \(key) is answered \(Py.r(a))")
                }
            }
            guard case .string(let w) = words else { throw .invalid("runs: the words of \(key) are not text") }
            if !w.codePointArray.isEmpty && status != .held { throw .invalid("runs: \(key) takes no words") }
            if case .string(let s) = a, qualities.contains(Py.text(s)), status != .offered && status != .held {
                throw .invalid("runs: \(key) takes no quality")
            }
            let open = status == .offered || status == .held
            if row["out"] != nil && (!open || !someOf(row["out"], run.flight)) {
                throw .invalid("runs: \(key) has not these flight days to leave out")
            }
            if row["in"] != nil && (!open || !someOf(row["in"], run.includable)) {
                throw .invalid("runs: \(key) has not these days to include")
            }
        }
        let cuts = Set(bounds.map(\.id))
        for e in try entries(answers, "cuts") {
            let key = Py.text(e.key)
            if !cuts.contains(key) { throw .invalid("cuts: \(Py.r(.string(e.key))) is not on this list") }
            if !(Py.eq(e.value, str("cut")) || Py.eq(e.value, str("same"))) {
                throw .invalid("cuts: \(key) is answered \(Py.r(e.value))")
            }
        }
    }

    static func str(_ s: String) -> JSONValue { .string(JSONString(s)) }

    static func entries(_ answers: JSONObject, _ name: String) throws(TripsError) -> [(key: JSONString, value: JSONValue)] {
        guard let v = answers[name] else { throw TripsError(type: "KeyError", message: "'\(name)'") }
        guard case .object(let o) = v else {
            throw TripsError(type: "AttributeError", message: "'\(Py.typeName(v))' object has no attribute 'items'")
        }
        return o.entries
    }

    /// `group`: the trips that the answers make, and the runs that make none, with why. A
    /// trip is what is between two cuts; a boundary with no answer is no cut.
    public static func group(_ runs: [any AnyRun], _ boundaries: [Boundary], _ answers: JSONObject)
        throws(TripsError) -> (drafts: [TripDraft], notMade: [NotMade])
    {
        let runs = inOrderAny(runs)
        try check(runs, boundaries, answers)
        let runAnswers = try entries(answers, "runs")
        var rowOf: [String: JSONObject] = [:]
        var words: [String: JSONString] = [:]
        for e in runAnswers {
            if case .object(let o) = e.value {
                rowOf[Py.text(e.key)] = o
                if case .string(let w)? = o["words"] { words[Py.text(e.key)] = w }
            }
        }
        var cuts: [String: JSONValue] = [:]
        for e in try entries(answers, "cuts") { cuts[Py.text(e.key)] = e.value }

        var stretches: [([any AnyRun], [String])] = []
        for (n, run) in runs.enumerated() {
            let openEnd = run.reasons.map(kindOf).contains("open") && !says(words[run.id] ?? JSONString(""))
            let edge = n > 0 ? boundaries[n - 1] : nil
            let said = edge.flatMap { cuts[$0.id] }
            if edge == nil || edge!.forced || openEnd || said.map({ Py.eq($0, str("cut")) }) == true {
                stretches.append(([], []))
            }
            stretches[stretches.count - 1].0.append(run)
        }

        var drafts: [TripDraft] = [], notMade: [NotMade] = []
        for (members, initial) in stretches {
            var holds = initial
            var rows: [TripRow] = []
            for run in members {
                let answer = rowOf[run.id]?["a"]
                if run.status == .there || run.status == .home || answer.map({ Py.eq($0, str("no")) }) == true {
                    continue
                }
                guard let answer, answer != .null else {
                    holds.append("\(run.id) is not answered")
                    continue
                }
                if Py.eq(answer, str("?")) {
                    holds.append("\(run.id) is answered with a question mark")
                } else if run.status == .held && !says(words[run.id] ?? JSONString(""))
                    && !(Py.eq(answer, str(one)) && oneWillDo(run))
                {
                    holds.append("\(run.id) needs words of yours")
                } else {
                    guard case .string(let q) = answer, let quality = Int(Py.text(q)) else {
                        holds.append("\(run.id) is not answered")
                        continue
                    }
                    rows.append(row(run, quality, rowOf[run.id]!))
                }
            }
            var once: [Int: any AnyRun] = [:]
            var order: [Int] = []
            for row in rows {
                if let first = once[row.run.region] {
                    if first.id != row.run.id {
                        holds.append("a trip has a region once, and \(first.id) and \(row.run.id) are of one region; "
                            + "press \"A new trip starts here\" somewhere between the two")
                    }
                } else {
                    once[row.run.region] = row.run
                    order.append(row.run.region)
                }
            }
            if !holds.isEmpty {
                notMade.append(NotMade(runs: members.map(\.id), reasons: holds))
            } else if !rows.isEmpty {
                drafts.append(TripDraft(rows: rows, dateFrom: rows.map(\.first).min()!, dateTo: rows.map(\.last).max()!,
                                        members: members.map(\.id)))
            }
        }
        return (drafts, notMade)
    }

    /// `stretches`: the places of the runs in each stretch that `group` makes when nothing
    /// is answered: at the first run, a forced boundary, and before an open run.
    public static func stretches(_ runs: [any AnyRun], _ boundaries: [Boundary]) -> [[Int]] {
        var out: [[Int]] = []
        for (n, run) in runs.enumerated() {
            if n == 0 || boundaries[n - 1].forced || run.reasons.map(kindOf).contains("open") { out.append([]) }
            out[out.count - 1].append(n)
        }
        return out
    }

    /// `in_focus`: the stretches a page with `focus` shows, and the stretch before each that
    /// starts at an open run with no forced boundary before it.
    public static func inFocus(_ runs: [any AnyRun], _ boundaries: [Boundary], _ focus: Set<Int>) -> [[Int]] {
        let parts = stretches(runs, boundaries)
        var shown = Set(parts.indices.filter { k in
            parts[k].contains { focus.contains(runs[$0].region) }
                && parts[k].contains { runs[$0].status != .there && runs[$0].status != .home }
        })
        for k in shown.sorted(by: >) {
            var k = k
            while k > 0 && !boundaries[parts[k][0] - 1].forced {
                k -= 1
                shown.insert(k)
            }
        }
        return shown.sorted().map { parts[$0] }
    }

    /// `sweep`: what the same photos come to at other settings of the gap.
    public static func sweep(_ obs: [Obs], visits: [Int: [Visit]], since: Day?, until: Day?, track: [TrackRow] = [],
                             gaps: [Int] = sweepGaps, fastKmh: Double? = nil, flightDays: Bool = true,
                             unplaced: [Day] = [], home: [Home] = []) throws(TripsError) -> [SweepRow]
    {
        var out: [SweepRow] = []
        for gap in gaps {
            let found = try findRuns(obs, gapDays: gap, track: track, flightDays: flightDays, unplaced: unplaced)
            let runs = try judge(found, obs, visits: visits, since: since, until: until, track: track, home: home)
            let cuts = boundaries(runs, gapDays: gap, obs: obs, fastKmh: fastKmh)
            out.append(SweepRow(gapDays: gap, runs: runs.count,
                                suggested: cuts.filter { !$0.suggestions.isEmpty && !$0.forced }.count,
                                held: runs.filter { $0.status == .held || $0.status == .fixed }.count))
        }
        return out
    }
}

/// A raw coordinate, as Python's tuple of two floats keys a dict.
struct Coordinate: Hashable {
    let lat: Double, lon: Double
}

/// A local day and a region, or none.
struct DayRegion: Hashable {
    let day: Day
    let region: Int?
}

/// `_Index`: what `judge` asks of the whole library, without reading it once per run.
final class TripIndex {
    let proofs: [Obs]
    let utcs: [Moment]
    let fast: [Moment]
    let unread: Set<Day>
    let stale: Set<Day>
    let conflict: Set<DayRegion>
    let against: Set<DayRegion>
    let seen: Set<DayRegion>
    private lazy var change: [Int] = {
        let n = proofs.count
        var out = [Int](repeating: n, count: n)
        if n >= 2 {
            for i in stride(from: n - 2, through: 0, by: -1) {
                out[i] = proofs[i].place.region == proofs[i + 1].place.region ? out[i + 1] : i + 1
            }
        }
        return out
    }()
    private lazy var latest: [(Day, Int?, Day)] = {
        let none = Trips.dayMin
        var (day, region, other): (Day, Int?, Day) = (none, nil, none)
        var out = [(day, region, other)]
        for o in proofs.reversed() {
            if o.place.region == region {
                day = max(day, o.day)
            } else if o.day > day {
                (day, region, other) = (o.day, o.place.region, day)
            } else {
                other = max(other, o.day)
            }
            out.append((day, region, other))
        }
        return out.reversed()
    }()

    init(_ obs: [Obs]) {
        let obs = Trips.own(obs)
        // A glasses shot is seen elsewhere only where the camera is too that day.
        let camera = Set(obs.filter { $0.shot.origin == .ownCamera && $0.shot.kind == .ground && $0.shot.use != .none }
            .map { DayRegion(day: $0.day, region: $0.place.region) })
        proofs = Evidence.stableSorted(obs.filter {
            $0.proof && ($0.shot.origin != .glasses || camera.contains(DayRegion(day: $0.day, region: $0.place.region)))
        }, by: Trips.utcLess)
        utcs = proofs.map(\.utc)
        fast = obs.filter { $0.shot.kind == .fast && $0.shot.takenUTC != nil }.map(\.utc).sorted()
        unread = Set(obs.filter { $0.place.state == .unread }.map(\.day))
        stale = Set(obs.filter { $0.place.state == .stale }.map(\.day))
        conflict = Set(obs.filter { $0.shot.kind == .conflict }.map { DayRegion(day: $0.day, region: $0.place.region) })
        against = Set(obs.filter { $0.shot.kind == .againstCamera }.map { DayRegion(day: $0.day, region: $0.place.region) })
        seen = Set(obs.filter { $0.shot.kind != .againstCamera }.map { DayRegion(day: $0.day, region: $0.place.region) })
    }

    /// The proofs from `i` up to `j` that are in another region.
    func elsewhere(_ region: Int, _ i: Int, _ j: Int) -> [Obs] {
        var out: [Obs] = []
        var i = i
        while i < j {
            if proofs[i].place.region == region {
                i = change[i]
            } else {
                out.append(proofs[i])
                i += 1
            }
        }
        return out
    }

    /// A proof elsewhere, later in UTC and on a later local day.
    func finished(_ run: Run) -> Bool {
        let (day, region, other) = latest[Shots.bisectRight(utcs, run.end)]
        return (region != run.region ? day : other) > run.last
    }

    /// A proof elsewhere strictly between the photos of two runs of one region.
    func leftBetween(_ a: Run, _ b: Run) -> Bool {
        !elsewhere(a.region, Shots.bisectRight(utcs, a.end), Shots.bisectLeft(utcs, b.start)).isEmpty
    }

    /// No proof elsewhere between the run's proof and a photo after it, or before it.
    func straight(_ run: Run, _ o: Obs, _ step: Int) -> Bool {
        let at = o.utc
        let (a, b) = step > 0 ? (run.end, at) : (at, run.start)
        return a < b && elsewhere(run.region, Shots.bisectLeft(utcs, a), Shots.bisectRight(utcs, b)).isEmpty
    }

    func fastWithin(_ start: Moment, _ end: Moment) -> Bool {
        Shots.bisectLeft(fast, start) < Shots.bisectRight(fast, end)
    }
}
