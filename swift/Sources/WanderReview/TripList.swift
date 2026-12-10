import Foundation
import WanderModel

// `plan/trip_list.py`: the list of runs the owner is asked about, the page it is on, and the
// answers to it. Everything the owner was shown is checked here and put into the one form
// that is hashed, saved, loaded and shown; what does not fit, or does not follow from the
// rest, is refused in Python's words. The recorded `trip_list` fixtures hold it to them.

/// `trip_list.PhotoTime`: when a photo was taken by its own clock, `zone` seconds ahead of UTC.
public struct PhotoTime: Sendable, Hashable {
    public let at: Moment
    public let zone: Int
}

/// `trip_list.ListedRun`: a judged run as the list keeps it.
public struct ListedRun: AnyRun, Hashable {
    public let region: Int
    public let name: String
    public let first: Day
    public let last: Day
    public let days: [Day]
    public let silent: [Day]
    public let photos: Int
    public let firstPhoto: PhotoTime
    public let lastPhoto: PhotoTime
    public let start: Moment
    public let end: Moment
    public let evidence: EvidenceGrade
    public let flags: [String]
    public let reasons: [String]
    /// As the file says, before it is checked against the reasons.
    public let statusText: JSONValue
    public let flight: [Day]
    public let flightPhotos: [[Int]]
    public let jump: [Day]
    public let jumpPhotos: [Int]
    public let includable: [Day]
    public let glasses: Int

    public var id: String { "\(region):\(first):\(last)" }
    public var status: RunStatus { Trips.statusOf(reasons) }

    /// `glasses_words`: what a run's proof rests on, where the glasses are in it.
    public var glassesWords: String {
        if glasses == 0 { return "" }
        if glasses == photos {
            return "every photo is of your glasses, with your phone's position: none is of your camera"
        }
        return "\(glasses) of the \(photos) photos are of your glasses, with your phone's position"
    }

    /// `_row_of(run, ListedRun)`: the run as JSON has it.
    var row: JSONObject {
        func days(_ ds: [Day]) -> JSONValue { .array(ds.map { TripList.str("\($0)") }) }
        var o = JSONObject([
            ("region", .int(region)), ("name", TripList.str(name)), ("first", TripList.str("\(first)")),
            ("last", TripList.str("\(last)")), ("days", days(self.days)), ("silent", days(silent)),
            ("photos", .int(photos)),
            ("first_photo", .object(JSONObject([("at", TripList.str("\(firstPhoto.at)")), ("zone", .int(firstPhoto.zone))]))),
            ("last_photo", .object(JSONObject([("at", TripList.str("\(lastPhoto.at)")), ("zone", .int(lastPhoto.zone))]))),
            ("start", TripList.str("\(start)+00:00")), ("end", TripList.str("\(end)+00:00")),
            ("evidence", TripList.str(evidence.rawValue)), ("flags", .array(flags.map(TripList.str))),
            ("reasons", .array(reasons.map(TripList.str))), ("status", statusText),
            ("flight", days(flight)), ("flight_photos", .array(flightPhotos.map { .array($0.map { .int($0) }) })),
            ("jump", days(jump)), ("jump_photos", .array(jumpPhotos.map { .int($0) })),
            ("includable", days(includable)),
        ])
        if glasses != 0 { o["glasses"] = .int(glasses) }
        return o
    }
}

/// A refusal with Python's `ValueError` words; the callers say where.
struct ListProblem: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// `trip_list.TripList`: one list of runs, with everything the owner was told beside it.
public struct TripList: Sendable {
    public static let format = 1
    public static let answersFormat = 1
    public static let maxAnswersBytes = 5_000_000
    public static let maxWords = 500
    public static let maxSaid = 2000
    public static let via = ["page", "chat"]
    /// How the glasses are held against the camera, in a list made with them.
    public static let glassesHeld = 3

    public let account: Int
    public let created: String
    public let params: JSONObject
    public let sources: [JSONObject]
    public let noTrack: Bool
    public let coverage: JSONObject
    public let leftOut: JSONObject
    public let sweep: [SweepRow]
    public let runs: [ListedRun]
    public let boundaries: [Boundary]
    public let visits: JSONObject
    public let trips: [JSONObject]

    static func str(_ s: String) -> JSONValue { .string(JSONString(s)) }

    /// How many map tiles, photos and rows of tracks could not be read.
    public var notRead: (tiles: Int, photos: Int, rows: Int) {
        (Self.int(coverage["tiles_unread"]), Self.int(coverage["unread_photos"]),
         sources.map { Self.int($0["skipped"]) }.reduce(0, +))
    }

    static func int(_ v: JSONValue?) -> Int { if case .int(let n)? = v { return n } else { return 0 } }

    /// `_content()`: what is hashed.
    public var content: JSONObject {
        JSONObject([
            ("format", .int(Self.format)), ("account", .int(account)), ("params", .object(params)),
            ("sources", .array(sources.map { .object($0) })), ("no_track", .bool(noTrack)),
            ("coverage", .object(coverage)), ("left_out", .object(leftOut)), ("visits", .object(visits)),
            ("trips", .array(trips.map { .object($0) })),
            ("sweep", .array(sweep.map { s in
                .object(JSONObject([("gap_days", .int(s.gapDays)), ("runs", .int(s.runs)),
                                    ("suggested", .int(s.suggested)), ("held", .int(s.held))]))
            })),
            ("runs", .array(runs.map { .object($0.row) })),
            ("boundaries", .array(boundaries.map { b in
                .object(JSONObject([("before", Self.str(b.before)), ("after", Self.str(b.after)),
                                    ("suggestions", .array(b.suggestions.map(Self.str))), ("forced", .bool(b.forced))]))
            })),
        ])
    }

    public func sha256() throws -> String { try Manifest.sha256Of(.object(content)) }

    /// `_stored()`: the file, and the page's data.
    public func stored() throws -> JSONObject {
        var o = JSONObject([("sha256", Self.str(try sha256())), ("created", Self.str(created))])
        for e in content.entries { o[e.key] = e.value }
        return o
    }

    /// `to_json()`: the bytes `save` writes.
    public func json() throws -> [UInt8] { try JSONWriter.encode(.object(try stored()), .list) }

    // MARK: making one

    /// `TripList(...)` and its `__post_init__`: every field read and checked, as Python reads
    /// it, from what JSON has; or the `PlanInvalid` message.
    static func make(_ f: JSONObject) throws(ListProblem) -> TripList {
        try checkFormat(f["format"] ?? .int(format))
        let account = try L.whole(f["account"]!, "account")
        for name in lists {
            guard case .array = f[name]! else { throw ListProblem("\(name) must be a list, not \(Py.r(f[name]!))") }
        }
        let created = try L.text(f["created"]!, "created")
        let params = try paramsOf(f["params"]!)
        let sources = try sourcesOf(f["sources"]!)
        let noTrack = try L.flag(f["no_track"]!, "no_track")
        let coverage = try counts(f["coverage"]!, ["tiles_read", "tiles_unread", "unread_photos"], "coverage")
        let leftOut = try counts(f["left_out"]!, leftOutNames, "left_out", optional: ["against_camera"])
        var sweep: [SweepRow] = []
        for (i, v) in arr(f["sweep"]!).enumerated() { sweep.append(try sweepOf(v, "sweep[\(i)]")) }
        var runs: [ListedRun] = []
        for (i, v) in arr(f["runs"]!).enumerated() { runs.append(try runOf(v, "runs[\(i)]")) }
        var bounds: [Boundary] = []
        for (i, v) in arr(f["boundaries"]!).enumerated() { bounds.append(try boundaryOf(v, "boundaries[\(i)]")) }
        let visits = try visitsOf(f["visits"]!, runs)
        let trips = try tripsOf(arr(f["trips"]!), runs)
        try checkSources(sources, noTrack: noTrack, params: params)
        try checkSweep(sweep)
        try checkRuns(runs, params)
        try checkHome(runs, homesOf(params))
        try checkBoundaries(runs, bounds, gapDays: int(params["gap_days"]))
        return TripList(account: account, created: created, params: params, sources: sources, noTrack: noTrack,
                        coverage: coverage, leftOut: leftOut, sweep: sweep, runs: runs, boundaries: bounds,
                        visits: visits, trips: trips)
    }

    static let lists = ["sources", "sweep", "runs", "boundaries", "trips"]
    static let fieldNames = ["account", "created", "params", "sources", "no_track", "coverage", "left_out", "sweep",
                             "runs", "boundaries", "visits", "trips", "format"]
    static let leftOutNames = ["other_origin", "no_place", "no_utc", "span_none", "conflict", "fast", "span_airports",
                               "unread", "stale", "nowhere", "nearest", "edge", "clock"]

    static func arr(_ v: JSONValue) -> [JSONValue] { if case .array(let a) = v { return a } else { return [] } }

    /// `TripList.load`: what `save` wrote, or `PlanInvalid` saying what is wrong with it.
    public static func load(_ data: [UInt8], path: String) throws(TripsError) -> TripList {
        let raw: JSONValue
        do { raw = try Manifest.jsonOf(data, path: path, what: "trip list") } catch {
            throw .invalid(error.description)
        }
        do throws(ListProblem) {
            guard case .object(let o) = raw else {
                throw ListProblem("a trip list is a JSON object, not \(Py.typeName(raw))")
            }
            if let f = o["format"] { try checkFormat(f) }
            _ = try L.fields(raw, ["sha256"] + fieldNames, "the trip list")
            for name in lists {
                guard case .array = o[name]! else { throw ListProblem("\(name) must be a list, not \(Py.r(o[name]!))") }
            }
            // As `load` reads them before the list is made of them, and again in it.
            for (i, row) in arr(o["sweep"]!).enumerated() { _ = try sweepOf(row, "sweep[\(i)]") }
            for (i, row) in arr(o["runs"]!).enumerated() { _ = try runOf(row, "runs[\(i)]") }
            for (i, row) in arr(o["boundaries"]!).enumerated() { _ = try boundaryOf(row, "boundaries[\(i)]") }
            let list: TripList
            do throws(ListProblem) { list = try make(o) } catch {
                throw ListProblem(error.message)  // PlanInvalid of the list, said where by the caller
            }
            let again: JSONObject
            do { again = try list.stored() } catch { throw ListProblem("\(error)") }
            if (try? Manifest.canonical(raw)) != (try? Manifest.canonical(.object(again))) {
                throw ListProblem("its content is not what its sha256 was taken of; it was changed after it was "
                    + "written, so build the list again")
            }
            return list
        } catch {
            throw .invalid("\(path): \(error.message)")
        }
    }

    static func checkFormat(_ v: JSONValue) throws(ListProblem) {
        if v != .int(format) { throw ListProblem("format \(Py.r(v)) is not \(format), the one this reads") }
    }

    // MARK: one reading of every part

    static func counts(_ raw: JSONValue, _ names: [String], _ what: String, optional: [String] = [])
        throws(ListProblem) -> JSONObject
    {
        let o = try L.fields(raw, names, what, optional: optional)
        var out = JSONObject()
        for name in names { out[name] = .int(try L.whole(o[name]!, "\(what).\(name)", low: 0)) }
        for name in optional where o[name] != nil { out[name] = .int(try L.whole(o[name]!, "\(what).\(name)", low: 1)) }
        return out
    }

    static func day(_ v: JSONValue, _ what: String) throws(ListProblem) -> Day { try L.date(v, what) }

    static func days(_ v: JSONValue, _ what: String) throws(ListProblem) -> [Day] {
        var out: [Day] = []
        for x in try L.listed(v, what) { out.append(try day(x, what)) }
        if zip(out, out.dropFirst()).contains(where: { $0 >= $1 }) {
            throw ListProblem("\(what) must be in order and each of them once")
        }
        return out
    }

    /// `_utc`: `YYYY-MM-DDTHH:MM:SS+00:00` and nothing else that means the same.
    static func utc(_ v: JSONValue, _ what: String) throws(ListProblem) -> Moment {
        let fail = ListProblem("\(what) must be YYYY-MM-DDTHH:MM:SS+00:00, not \(Py.r(v))")
        guard case .string(let s) = v else { throw fail }
        let text = Py.text(s)
        guard text.hasSuffix("+00:00"), let m = isoMoment(String(text.dropLast(6))), "\(m)+00:00" == text else {
            throw fail
        }
        return m
    }

    /// `review._at`: a photo's own clock, which has no zone, in its one spelling.
    static func at(_ v: JSONValue, _ what: String) throws(ListProblem) -> Moment {
        let fail = ListProblem("\(what) must be YYYY-MM-DDTHH:MM:SS with no zone, not \(Py.r(v))")
        guard case .string(let s) = v, let m = isoMoment(Py.text(s)), "\(m)" == Py.text(s) else { throw fail }
        return m
    }

    /// `YYYY-MM-DDTHH:MM:SS[.ffffff]`, with a real date and time, or nil.
    static func isoMoment(_ text: String) -> Moment? {
        let parts = text.split(separator: "T", omittingEmptySubsequences: false)
        guard parts.count == 2, let day = try? Day.fromisoformat(JSONString(String(parts[0]))) else { return nil }
        let clock = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        let hms = clock[0].split(separator: ":", omittingEmptySubsequences: false)
        guard hms.count == 3, hms.allSatisfy({ $0.count == 2 && $0.allSatisfy { ("0"..."9").contains($0) } }),
              let h = Int(hms[0]), let mi = Int(hms[1]), let se = Int(hms[2]), h < 24, mi < 60, se < 60
        else { return nil }
        var micro = 0
        if clock.count == 2 {
            guard clock[1].count == 6, clock[1].allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
            micro = Int(clock[1])!
        } else if clock.count > 2 { return nil }
        return Moment(day, hour: h, minute: mi, second: se, microsecond: micro)
    }

    static let flagKinds: Set<String> = ["conflict", "against camera", "evidence thin", "fast near", "track", Trips.homePart]
    static let reasonKinds = Trips.releasedByWords.union(Trips.neverReleased).union(["there", "home"])
        .subtracting(["not judged"])
    static let suggestionKinds: Set<String> = ["fast", "gap", "profile", "home"]

    static func texts(_ v: JSONValue, _ kinds: Set<String>, _ what: String) throws(ListProblem) -> [String] {
        var out: [String] = []
        for x in try L.listed(v, what) { out.append(try L.text(x, what)) }
        for t in out where !kinds.contains(Trips.kindOf(t)) {
            throw ListProblem("\(what): \(Py.r(str(t))) is of no kind that this version knows")
        }
        return out
    }

    static func photoTime(_ raw: JSONValue, _ what: String) throws(ListProblem) -> PhotoTime {
        let o = try L.fields(raw, ["at", "zone"], what)
        let zone = try L.whole(o["zone"]!, "\(what).zone")
        if !(-12 * 3600...14 * 3600).contains(zone) { throw ListProblem("\(what).zone: \(zone) seconds is no clock's") }
        return PhotoTime(at: try at(o["at"]!, "\(what).at"), zone: zone)
    }

    static let runFields = ["region", "name", "first", "last", "days", "silent", "photos", "first_photo", "last_photo",
                            "start", "end", "evidence", "flags", "reasons", "status", "flight", "flight_photos", "jump",
                            "jump_photos", "includable"]

    /// `_run_of`
    static func runOf(_ raw: JSONValue, _ what: String) throws(ListProblem) -> ListedRun {
        let o = try L.fields(raw, runFields, what, optional: ["glasses"])
        let gradeValue = o["evidence"]!
        guard case .string(let g) = gradeValue, let grade = EvidenceGrade(rawValue: Py.text(g)) else {
            throw ListProblem("\(what).evidence must be one of strong, serial, thin, none, not \(Py.r(gradeValue))")
        }
        let region = try L.whole(o["region"]!, "\(what).region")
        let name = try L.text(o["name"]!, "\(what).name")
        let first = try day(o["first"]!, "\(what).first"), last = try day(o["last"]!, "\(what).last")
        let ds = try days(o["days"]!, "\(what).days"), silent = try days(o["silent"]!, "\(what).silent")
        let photos = try L.whole(o["photos"]!, "\(what).photos", low: 1)
        let fp = try photoTime(o["first_photo"]!, "\(what).first_photo")
        let lp = try photoTime(o["last_photo"]!, "\(what).last_photo")
        let start = try utc(o["start"]!, "\(what).start"), end = try utc(o["end"]!, "\(what).end")
        let flags = try texts(o["flags"]!, flagKinds, "\(what).flags")
        let reasons = try texts(o["reasons"]!, reasonKinds, "\(what).reasons")
        let flight = try days(o["flight"]!, "\(what).flight")
        let fphotos = try flightPhotos(o["flight_photos"]!, "\(what).flight_photos")
        let jump = try days(o["jump"]!, "\(what).jump")
        var jphotos: [Int] = []
        for n in try L.listed(o["jump_photos"]!, "\(what).jump_photos") {
            jphotos.append(try L.whole(n, "\(what).jump_photos", low: 1))
        }
        let includable = try days(o["includable"]!, "\(what).includable")
        let glasses = try o["glasses"].map { v throws(ListProblem) in try L.whole(v, "\(what).glasses", low: 1) } ?? 0
        let run = ListedRun(region: region, name: name, first: first, last: last, days: ds, silent: silent,
                            photos: photos, firstPhoto: fp, lastPhoto: lp, start: start, end: end, evidence: grade,
                            flags: flags, reasons: reasons, statusText: o["status"]!, flight: flight,
                            flightPhotos: fphotos, jump: jump, jumpPhotos: jphotos, includable: includable,
                            glasses: glasses)
        if run.glasses > run.photos { throw ListProblem("\(what).glasses: \(run.glasses) of \(run.photos) photos") }
        if run.days.isEmpty || (run.days + run.flight).min()! != first || (run.days + run.flight).max()! != last {
            throw ListProblem("\(what).days must be from first to last")
        }
        let before = flight.filter { $0 < ds[0] }, after = flight.filter { $0 > ds[ds.count - 1] }
        if max(before.count, after.count) > 1 || before + after != flight {
            throw ListProblem("\(what).flight must be one day beside the days at each end, at most")
        }
        if fphotos.count != flight.count { throw ListProblem("\(what).flight_photos must be of each flight day") }
        if jump.contains(where: { first <= $0 && $0 <= last }) || jphotos.count != jump.count {
            throw ListProblem("\(what).jump must be days beside the run, with the photos of each")
        }
        for side in [{ (d: Day) in d < ds[0] }, { (d: Day) in d > ds[ds.count - 1] }]
        where (flight + jump).filter(side).count > 1 {
            throw ListProblem("\(what).jump must be one day at an end that has no flight day")
        }
        if !Set(includable).isSubset(of: Set(jump)) {
            throw ListProblem("\(what).includable must be some of the days of jump")
        }
        if photos < ds.count { throw ListProblem("\(what).photos: \(photos) photos on \(ds.count) days") }
        if silent.contains(where: { ds.contains($0) || !(first < $0 && $0 < last) }) {
            throw ListProblem("\(what).silent must be days between, with no photo")
        }
        if beyond(run).contains(where: { !silent.contains($0) }) {
            throw ListProblem("\(what).flight must have silent days only between it and the days")
        }
        for (photo, label) in [(fp, "first_photo"), (lp, "last_photo")] where !ds.contains(photo.at.day) {
            throw ListProblem("\(what).\(label) is on none of its days")
        }
        if start > end { throw ListProblem("\(what).start is after its end") }
        let wanted = Trips.statusOf(reasons)
        if o["status"]! != str(wanted.rawValue) {
            throw ListProblem("\(what).status: \(Py.r(o["status"]!)) does not follow from its reasons, which make it "
                + wanted.rawValue)
        }
        if !includable.isEmpty && wanted != .offered && wanted != .held {
            throw ListProblem("\(what).includable: a run that takes no quality includes no day")
        }
        if wanted == .there && Set(reasons.map(Trips.kindOf)) != ["there"] {
            throw ListProblem("\(what).reasons: a run that is there has no other reason")
        }
        if wanted == .home && reasons != [Trips.home] {
            throw ListProblem("\(what).reasons: a run that is home has no other reason")
        }
        if flags.contains("evidence thin") != (grade == .thin || grade == .none) {
            throw ListProblem("\(what).evidence: \(grade.rawValue) and the flag 'evidence thin' do not agree")
        }
        return run
    }

    /// `_beyond`: the days between a flight day and the proof.
    static func beyond(_ run: ListedRun) -> [Day] {
        var out: [Day] = []
        for (a, b) in [(run.first, run.days[0]), (run.days[run.days.count - 1], run.last)] {
            let span = b.days(since: a)
            if span > 1 { for n in 1..<span { out.append(a.adding(days: n)) } }
        }
        return out
    }

    static func flightPhotos(_ v: JSONValue, _ what: String) throws(ListProblem) -> [[Int]] {
        var out: [[Int]] = []
        for pair in try L.listed(v, what) {
            var counts: [Int] = []
            for n in try L.listed(pair, what) { counts.append(try L.whole(n, what, low: 0)) }
            if counts.count != 2 || counts[0] < 1 {
                throw ListProblem("\(what): \(Py.r(pair)) is not how many photos at speed, one at least, and beside a "
                    + "jump there are on a day")
            }
            out.append(counts)
        }
        return out
    }

    static func boundaryOf(_ raw: JSONValue, _ what: String) throws(ListProblem) -> Boundary {
        let o = try L.fields(raw, ["before", "after", "suggestions", "forced"], what)
        return Boundary(before: try L.text(o["before"]!, "\(what).before"), after: try L.text(o["after"]!, "\(what).after"),
                        suggestions: try texts(o["suggestions"]!, suggestionKinds, "\(what).suggestions"),
                        forced: try L.flag(o["forced"]!, "\(what).forced"))
    }

    static func sweepOf(_ raw: JSONValue, _ what: String) throws(ListProblem) -> SweepRow {
        let o = try L.fields(raw, ["gap_days", "runs", "suggested", "held"], what)
        return SweepRow(gapDays: try L.whole(o["gap_days"]!, "\(what).gap_days", low: 1),
                        runs: try L.whole(o["runs"]!, "\(what).runs", low: 0),
                        suggested: try L.whole(o["suggested"]!, "\(what).suggested", low: 0),
                        held: try L.whole(o["held"]!, "\(what).held", low: 0))
    }

    static let speedNames = ["fast_kmh", "min_leg_km", "impossible_kmh", "impossible_km", "burst_minutes"]

    /// `_params_of`
    static func paramsOf(_ raw: JSONValue) throws(ListProblem) -> JSONObject {
        let o = try L.fields(raw, ["since", "until", "gap_days", "speeds", "spans", "flight_days"], "params",
                             optional: ["focus", "home", "origins", "glasses_held"])
        let speeds = try L.fields(o["speeds"]!, speedNames, "params.speeds")
        var extra = JSONObject()
        if let f = o["focus"] {
            var focus: [Int] = []
            for r in try L.listed(f, "params.focus") { focus.append(try L.whole(r, "params.focus")) }
            if focus.isEmpty || focus != Set(focus).sorted() {
                throw ListProblem("params.focus must be region ids, in order and each of them once")
            }
            extra["focus"] = .array(focus.map { .int($0) })
        }
        if let h = o["home"] { extra["home"] = .array(try homes(h).map { .object($0) }) }
        if let v = o["origins"] {
            let origins = try L.listed(v, "params.origins")
            let names = origins.compactMap { x -> String? in if case .string(let s) = x { return Py.text(s) } else { return nil } }
            if origins.isEmpty || names.count != origins.count || names != Set(names).sorted(by: Evidence.codePointLess)
                || !Set(names).isSubset(of: Set(Origin.cameras.map(\.rawValue))) || !names.contains("own-camera")
                || names == ["own-camera"]
            {
                throw ListProblem("params.origins must be own-camera and the glasses, in order")
            }
            extra["origins"] = v
            if o["glasses_held"] != .int(glassesHeld) {
                throw ListProblem("this list was made with the glasses before they were held against your camera as "
                    + "they are now; run trips review again")
            }
            extra["glasses_held"] = .int(glassesHeld)
        } else if o["glasses_held"] != nil {
            throw ListProblem("params.glasses_held is for a list made with the glasses")
        }
        var out = JSONObject()
        out["since"] = str("\(try L.date(o["since"]!, "params.since"))")
        out["until"] = o["until"]! == .null ? .null : str("\(try L.date(o["until"]!, "params.until"))")
        out["gap_days"] = .int(try L.whole(o["gap_days"]!, "params.gap_days", low: 1))
        var sp = JSONObject()
        for k in speedNames { sp[k] = .double(try L.number(speeds[k]!, "params.speeds.\(k)")) }
        out["speeds"] = .object(sp)
        out["spans"] = .bool(try L.flag(o["spans"]!, "params.spans"))
        out["flight_days"] = .bool(try L.flag(o["flight_days"]!, "params.flight_days"))
        for e in extra.entries { out[e.key] = e.value }
        return out
    }

    /// `_homes`
    static func homes(_ value: JSONValue) throws(ListProblem) -> [JSONObject] {
        var out: [JSONObject] = []
        for (i, row) in try L.listed(value, "params.home").enumerated() {
            let what = "params.home[\(i)]"
            let o = try L.fields(row, ["region", "from", "to"], what)
            var ends: [String?] = []
            for k in ["from", "to"] { ends.append(o[k]! == .null ? nil : "\(try L.date(o[k]!, "\(what).\(k)"))") }
            if let a = ends[0], let b = ends[1], a > b { throw ListProblem("\(what): from \(a) is after to \(b)") }
            out.append(JSONObject([("region", .int(try L.whole(o["region"]!, "\(what).region"))),
                                   ("from", ends[0].map(str) ?? .null), ("to", ends[1].map(str) ?? .null)]))
        }
        let keys = out.map(homeKey)
        let sortedKeys = Evidence.stableSorted(keys, by: homeKeyLess)
        let canon = Set(out.map { (try? Manifest.canonical(.object($0))) ?? [] })
        if out.isEmpty || !zip(keys, sortedKeys).allSatisfy({ $0 == $1 }) || canon.count < out.count {
            throw ListProblem("params.home must be ranges, in order and each of them once")
        }
        return out
    }

    struct HomeKey: Equatable { let region: Int, from: String, to: String }
    static func homeKey(_ row: JSONObject) -> HomeKey {
        HomeKey(region: int(row["region"]), from: text(row["from"]) ?? "", to: text(row["to"]) ?? "9999")
    }
    static func homeKeyLess(_ a: HomeKey, _ b: HomeKey) -> Bool {
        if a.region != b.region { return a.region < b.region }
        if a.from != b.from { return Evidence.codePointLess(a.from, b.from) }
        return Evidence.codePointLess(a.to, b.to)
    }
    static func text(_ v: JSONValue?) -> String? { if case .string(let s)? = v { return Py.text(s) } else { return nil } }

    /// `homes_of`: the home ranges of the params, as `judge` takes them.
    public static func homesOf(_ params: JSONObject) -> [Home] {
        arr(params["home"] ?? .array([])).map { row in
            guard case .object(let o) = row else { return Home(region: 0) }
            func d(_ k: String) -> Day? { text(o[k]).flatMap { try? Day.fromisoformat(JSONString($0)) } }
            return Home(region: int(o["region"]), first: d("from"), last: d("to"))
        }
    }

    /// `home_ranges`: homes as the params of a list have them, each once, in order.
    public static func homeRanges(_ homes: [Home]) -> JSONValue {
        var rows: [JSONObject] = []
        var seen = Set<[UInt8]>()
        for h in homes {
            let row = JSONObject([("region", .int(h.region)), ("from", h.first.map { str("\($0)") } ?? .null),
                                  ("to", h.last.map { str("\($0)") } ?? .null)])
            if seen.insert((try? Manifest.canonical(.object(row))) ?? []).inserted { rows.append(row) }
        }
        return .array(Evidence.stableSorted(rows) { homeKeyLess(homeKey($0), homeKey($1)) }.map { .object($0) })
    }

    static func checkHome(_ runs: [ListedRun], _ homes: [Home]) throws(ListProblem) {
        for run in runs {
            let inside = homes.contains { $0.holds(run) }
            let part = !inside && homes.contains { $0.touches(run) }
            if (run.status == .home) != inside {
                throw ListProblem("runs: \(run.id) is home exactly where a home range has all its days")
            }
            if run.flags.contains(Trips.homePart) != part {
                throw ListProblem("runs: \(run.id) is flagged 'home part' exactly where a home range has some of its "
                    + "days and not all")
            }
        }
    }

    static let sourceKinds = ["photos", "track", "spans"]

    /// `_sources_of`
    static func sourcesOf(_ value: JSONValue) throws(ListProblem) -> [JSONObject] {
        var out: [JSONObject] = []
        for (i, row) in arr(value).enumerated() {
            let what = "sources[\(i)]"
            let o = try L.fields(row, ["kind", "label", "sha256", "first", "last", "count", "skipped"], what)
            let kindValue = o["kind"]!
            let label = try L.text(o["label"]!, "\(what).label")
            let sha = o["sha256"]!
            guard case .string(let k) = kindValue, sourceKinds.contains(Py.text(k)) else {
                throw ListProblem("\(what).kind must be one of photos, track, spans, not \(Py.r(kindValue))")
            }
            let kind = Py.text(k)
            if label.isEmpty || label.contains("/") || label.contains("\\") {
                throw ListProblem("\(what).label must be a name without a directory, not \(Py.r(str(label)))")
            }
            if sha != .null {
                guard case .string(let s) = sha, s.codePointArray.count == 64,
                      s.codePointArray.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) })
                else { throw ListProblem("\(what).sha256 must be 64 hex digits or null, not \(Py.r(sha))") }
            }
            if sha == .null && kind != "photos" { throw ListProblem("\(what).sha256: a \(kind) file has one") }
            let count = try L.whole(o["count"]!, "\(what).count", low: 0)
            let skipped = try L.whole(o["skipped"]!, "\(what).skipped", low: 0)
            if skipped != 0 && kind != "track" { throw ListProblem("\(what).skipped: only a track has rows") }
            var ends: [String?] = []
            for k in ["first", "last"] { ends.append(o[k]! == .null ? nil : "\(try L.date(o[k]!, "\(what).\(k)"))") }
            let none = ends[0] == nil && ends[1] == nil
            if none != (count == 0) || (ends.contains(where: { $0 == nil }) && ends.contains(where: { $0 != nil })) {
                throw ListProblem("\(what).first and last are its days, where there is anything in it")
            }
            if count != 0, let a = ends[0], let b = ends[1], a > b { throw ListProblem("\(what).first is after its last") }
            out.append(JSONObject([("kind", str(kind)), ("label", str(label)), ("sha256", sha),
                                   ("first", ends[0].map(str) ?? .null), ("last", ends[1].map(str) ?? .null),
                                   ("count", .int(count)), ("skipped", .int(skipped))]))
        }
        return Evidence.stableSorted(out) { a, b in
            let (x, y) = (sourceKinds.firstIndex(of: text(a["kind"])!)!, sourceKinds.firstIndex(of: text(b["kind"])!)!)
            if x != y { return x < y }
            let (la, lb) = (text(a["label"])!, text(b["label"])!)
            if la != lb { return Evidence.codePointLess(la, lb) }
            let (ca, cb) = ((try? Manifest.canonical(.object(a))) ?? [], (try? Manifest.canonical(.object(b))) ?? [])
            return ca.lexicographicallyPrecedes(cb)
        }
    }

    static func checkSources(_ sources: [JSONObject], noTrack: Bool, params: JSONObject) throws(ListProblem) {
        func n(_ kind: String) -> Int { sources.filter { text($0["kind"]) == kind }.count }
        if n("photos") != 1 { throw ListProblem("sources: the photos are there once") }
        if noTrack != (n("track") == 0) {
            throw ListProblem("no_track: there is a track, or the owner said that there is none")
        }
        if n("spans") != (params["spans"] == .bool(true) ? 1 : 0) {
            throw ListProblem("params.spans and the spans file in sources do not agree")
        }
    }

    static func checkSweep(_ rows: [SweepRow]) throws(ListProblem) {
        if zip(rows, rows.dropFirst()).contains(where: { $0.gapDays >= $1.gapDays }) {
            throw ListProblem("sweep: the gaps must be in order and each of them once")
        }
    }

    /// `_reach`: the first and the last day that a row of the run can have.
    static func reach(_ run: some AnyRun) -> (Day, Day) {
        ((run.includable + [run.first, run.last]).min()!, (run.includable + [run.last, run.first]).max()!)
    }

    static func checkRuns(_ runs: [ListedRun], _ params: JSONObject) throws(ListProblem) {
        let gap = int(params["gap_days"])
        let flightDays = params["flight_days"] == .bool(true)
        let origins = arr(params["origins"] ?? .array([])).compactMap { text($0) }
        var seen = Set<String>()
        for run in runs {
            if run.glasses != 0 && !origins.contains("glasses") {
                throw ListProblem("runs: \(run.id) has photos of the glasses, and the list was made without them")
            }
            if !run.flight.isEmpty && !flightDays {
                throw ListProblem("runs: \(run.id) has a flight day, and the list says there are none")
            }
            let bey = beyond(run)
            let early = bey.filter { $0 < run.days[0] }.count, late = bey.count - early
            if [early, late].contains(where: { $0 > 0 && $0 >= gap }) {
                throw ListProblem("runs: \(run.id) has a flight day too far from its days")
            }
            if !run.jump.isEmpty && !flightDays {
                throw ListProblem("runs: \(run.id) has a day beside a jump, and the list says there are none")
            }
            if run.jump.contains(where: { d in
                min(abs(d.days(since: run.first)), abs(d.days(since: run.last))) > gap
            }) {
                throw ListProblem("runs: \(run.id) has a day beside a jump too far from its days")
            }
            if !seen.insert(run.id).inserted { throw ListProblem("runs: \(run.id) is there twice") }
        }
        let byReach = Evidence.stableSorted(runs) { a, b in
            if a.region != b.region { return a.region < b.region }
            let (x, y) = (reach(a), reach(b))
            return x.0 != y.0 ? x.0 < y.0 : x.1 < y.1
        }
        for (a, b) in zip(byReach, byReach.dropFirst()) where a.region == b.region && reach(b).0 <= reach(a).1 {
            throw ListProblem("runs: \(a.id) and \(b.id) are of one region and can share a day")
        }
        if Trips.inOrder(runs).map(\.id) != runs.map(\.id) {
            throw ListProblem("runs must be in the order of their photos")
        }
    }

    static func checkBoundaries(_ runs: [ListedRun], _ bounds: [Boundary], gapDays: Int) throws(ListProblem) {
        let pairs = zip(runs, runs.dropFirst()).map { "\($0.id)|\($1.id)" }
        if pairs.count != bounds.count || zip(zip(runs, runs.dropFirst()), bounds).contains(where: { p, b in
            p.0.id != b.before || p.1.id != b.after
        }) {
            throw ListProblem("boundaries must be one between every two runs, in their order")
        }
        for ((a, b), edge) in zip(zip(runs, runs.dropFirst()), bounds) {
            let kinds = Set(edge.suggestions.map(Trips.kindOf))
            let forced = Trips.cutsItselfOff(a) || Trips.cutsItselfOff(b)
            let profile = Trips.onProfile(a) || Trips.onProfile(b)
            let home = a.status == .home || b.status == .home
            if edge.forced != forced || kinds.contains("profile") != profile
                || edge.suggestions.contains(Trips.homeCut) != home || kinds.contains("home") != home
            {
                throw ListProblem("boundaries: \(edge.id) is forced, and says why, exactly where a run beside it is on "
                    + "the profile or home")
            }
            if kinds.contains("gap") != (b.first.days(since: a.last) > gapDays) {
                throw ListProblem("boundaries: \(edge.id) and its gap do not agree with gap_days")
            }
        }
    }

    // MARK: the profile, in the form that is hashed

    static let visitFields = ["id", "date_from", "date_to", "quality", "trip_id"]

    /// `_when_text`: an end of a visit, in the API's own spelling.
    static func whenText(_ v: JSONValue, _ what: String) throws(ListProblem) -> JSONValue {
        if v == .null { return .null }
        guard case .string = v else { throw ListProblem("\(what): \(Py.r(v)) is no date") }
        switch Validate.parseWhen(v) {
        case .failure(let e): throw ListProblem("\(what): \(e.message)")
        case .success(.date(let d)?): return str("\(d)")
        case .success(.year(let y)?): return str(String(y))
        case .success(nil): return .null
        }
    }

    static func visitOf(_ row: JSONValue, _ what: String) throws(ListProblem) -> JSONObject {
        let o = try L.fields(row, visitFields, what)
        let id = try L.whole(o["id"]!, "\(what).id")
        let from = try whenText(o["date_from"]!, "\(what).date_from")
        let to = try whenText(o["date_to"]!, "\(what).date_to")
        let quality = try L.whole(o["quality"]!, "\(what).quality", low: 0)
        let trip: JSONValue = o["trip_id"]! == .null ? .null : .int(try L.whole(o["trip_id"]!, "\(what).trip_id"))
        return JSONObject([("id", .int(id)), ("date_from", from), ("date_to", to), ("quality", .int(quality)),
                           ("trip_id", trip)])
    }

    /// `_sorted`: by id, then by the canonical JSON.
    static func sortedRows(_ rows: [JSONObject]) -> [JSONObject] {
        Evidence.stableSorted(rows) { a, b in
            let (x, y) = (int(a["id"]), int(b["id"]))
            if x != y { return x < y }
            return ((try? Manifest.canonical(.object(a))) ?? []).lexicographicallyPrecedes((try? Manifest.canonical(.object(b))) ?? [])
        }
    }

    static func visitsOf(_ raw: JSONValue, _ runs: [ListedRun]) throws(ListProblem) -> JSONObject {
        guard case .object(let o) = raw else { throw ListProblem("visits must be an object, not \(Py.r(raw))") }
        let wanted = Set(runs.map { String($0.region) })
        let keys = o.entries.map { Py.text($0.key) }
        if Set(keys) != wanted || keys.count != wanted.count {
            throw ListProblem("visits must have the regions of the runs and no others, not "
                + Py.r(.array(keys.sorted(by: Evidence.codePointLess).map(str))))
        }
        var out = JSONObject()
        for region in wanted.sorted(by: { Int($0)! < Int($1)! }) {
            var rows: [JSONObject] = []
            for row in try L.listed(o[region]!, "visits[\(region)]") { rows.append(try visitOf(row, "visits[\(region)]")) }
            out[region] = .array(sortedRows(rows).map { .object($0) })
        }
        return out
    }

    static func tripOf(_ row: JSONValue, _ what: String) throws(ListProblem) -> JSONObject {
        let o = try L.fields(row, ["id", "date_from", "date_to", "description"], what)
        var out = JSONObject([("id", .int(try L.whole(o["id"]!, "\(what).id")))])
        for name in ["date_from", "date_to", "description"] {
            out[name] = o[name]! == .null ? .null : str(try L.text(o[name]!, "\(what).\(name)"))
        }
        return out
    }

    /// `_trip_end`: an end of a trip's header; one that cannot be read is none.
    static func tripEnd(_ v: JSONValue?) -> VisitEnd {
        guard let v, case .success(let w) = Validate.parseWhen(v) else { return .absent }
        switch w {
        case .date(let d)?: return .day(d)
        case .year(let y)?: return .year(y)
        case nil: return .absent
        }
    }

    /// `_over`: whether a trip can have a day of the run, or one that may be included.
    static func over(_ trip: JSONObject, _ run: some AnyRun) -> Bool {
        let ends = [tripEnd(trip["date_from"]), tripEnd(trip["date_to"])]
        if ends == [.absent, .absent] { return false }
        let (a, b) = Trips.ends(ends[0]), (c, d) = Trips.ends(ends[1])
        let (lo, hi) = a <= d ? (a, d) : (c, b)
        let (first, last) = reach(run)
        return lo <= last && first <= hi
    }

    static func tripsOf(_ rows: [JSONValue], _ runs: [ListedRun]) throws(ListProblem) -> [JSONObject] {
        var out: [JSONObject] = []
        for (i, row) in rows.enumerated() { out.append(try tripOf(row, "trips[\(i)]")) }
        if Set(out.map { int($0["id"]) }).count != out.count { throw ListProblem("trips: one is there twice") }
        let apart = out.filter { t in !runs.contains { over(t, $0) } }.map { int($0["id"]) }
        if !apart.isEmpty { throw ListProblem("trips: \(Py.r(.array(apart.map { .int($0) }))) over none of these days") }
        return sortedRows(out)
    }

    /// `visits_rows`: every visit of `regions`, as the list has them. `visits` has each
    /// region's rows under the region, as a number or as text; one not there was not read.
    public static func visitsRows(_ visits: [(key: JSONValue, rows: [JSONValue])], regions: [Int])
        throws(TripsError) -> JSONObject
    {
        var out = JSONObject()
        do throws(ListProblem) {
            for region in Set(regions).sorted() {
                let rows = visits.first { $0.key == .int(region) }?.rows
                    ?? visits.first { $0.key == str(String(region)) }?.rows
                guard let rows else {
                    throw ListProblem("no list of visits for region \(region); read it first, for a list that was not "
                        + "read is not an empty one")
                }
                var got: [JSONObject] = []
                for v in rows {
                    let what = "a visit of region \(region)"
                    let o = try L.fields(v, ["region"] + visitFields, what)
                    if o["region"]! != .int(region) { throw ListProblem("\(what) is of region \(Py.r(o["region"]!))") }
                    got.append(try visitOf(.object(JSONObject(visitFields.map { ($0, o[$0]!) })), what))
                }
                out[String(region)] = .array(sortedRows(got).map { .object($0) })
            }
        } catch {
            throw .invalid(error.message)
        }
        return out
    }

    /// `trips_rows`: the headers of the trips over the days of `runs`.
    public static func tripsRows(_ trips: [JSONValue], runs: [any AnyRun]) throws(TripsError) -> [JSONObject] {
        var out: [Int: JSONObject] = [:]
        var order: [Int] = []
        do throws(ListProblem) {
            for raw in trips {
                guard case .object(let o) = raw else { throw ListProblem("a trip must be an object, not \(Py.r(raw))") }
                var row = JSONObject([("id", liveID(o["id"]))])
                for k in ["date_from", "date_to", "description"] { row[k] = o[k] ?? .null }
                let trip = try tripOf(.object(row), "a trip")
                let id = int(trip["id"])
                if runs.contains(where: { over(trip, $0) }) {
                    if let was = out[id] {
                        if was != trip { throw ListProblem("trip \(id) is listed twice, and not the same") }
                    } else {
                        out[id] = trip
                        order.append(id)
                    }
                }
            }
        } catch {
            throw .invalid(error.message)
        }
        return sortedRows(order.map { out[$0]! })
    }

    /// `client._whole`: an int, or the digits of one, or nothing.
    static func liveID(_ v: JSONValue?) -> JSONValue {
        switch v {
        case .int(let n)?: return .int(n)
        case .string(let s)?:
            let t = Py.text(s)
            if !t.isEmpty, t.count <= 10, t.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) { return .int(Int(t)!) }
            return .null
        default: return .null
        }
    }

    // MARK: building one

    /// `left_out`: how many photos of these dates are no proof, by reason, the first that holds.
    public static func leftOut(_ obs: [Obs], since: Day?, until: Day?, otherOrigin: Int = 0, noPlace: Int = 0) -> JSONObject {
        var out = JSONObject(leftOutNames.map { ($0, JSONValue.int(0)) })
        out["other_origin"] = .int(otherOrigin)
        out["no_place"] = .int(noPlace)
        for o in obs where (since.map { o.day >= $0 } ?? true) && (until.map { o.day <= $0 } ?? true) {
            if let why = whyNot(o) { out[why] = .int(int(out[why]) + 1) }
        }
        return out
    }

    static func whyNot(_ o: Obs) -> String? {
        let s = o.shot
        if !Origin.cameras.contains(s.origin) { return "other_origin" }
        if s.takenUTC == nil { return "no_utc" }
        if s.use == .none { return "span_none" }
        if [.conflict, .againstCamera, .fast].contains(s.kind) { return s.kind.rawValue }
        if s.use == .airports { return "span_airports" }
        if o.place.state != .inside { return o.place.state.rawValue }
        return o.proof ? nil : "clock"
    }

    /// `build_list`: the list of these judged runs and their boundaries.
    public static func build(_ runs: [Run], _ boundaries: [Boundary], account: Int, created: String, names: [Int: JSONString],
                             visits: [(key: JSONValue, rows: [JSONValue])], trips: [JSONValue], params: JSONValue,
                             sources: [JSONValue], noTrack: Bool, coverage: JSONValue, leftOut: JSONValue,
                             sweep: [SweepRow], assets: [String: PhotoAsset]) throws(TripsError) -> TripList
    {
        let runs = Trips.inOrder(runs)
        let missing = Set(runs.map(\.region)).subtracting(names.keys).sorted()
        if !missing.isEmpty { throw .invalid("no name for region " + missing.map(String.init).joined(separator: ", ")) }
        let listed = runs.map { run in
            // As `text` reads it: half a surrogate pair is no reason to refuse, and is replaced.
            listedRun(run, (try? L.text(.string(names[run.region]!), "name")) ?? "", Trips.evidenceGrade(run, assets))
        }
        let visitsJSON = try visitsRows(visits, regions: runs.map(\.region))
        let tripsJSON = try tripsRows(trips, runs: runs)
        let fields = JSONObject([
            ("account", .int(account)), ("created", str(created)), ("params", params), ("sources", .array(sources)),
            ("no_track", .bool(noTrack)), ("coverage", coverage), ("left_out", leftOut),
            ("sweep", .array(sweep.map { s in
                .object(JSONObject([("gap_days", .int(s.gapDays)), ("runs", .int(s.runs)),
                                    ("suggested", .int(s.suggested)), ("held", .int(s.held))]))
            })),
            ("runs", .array(listed.map { .object($0.row) })),
            ("boundaries", .array(boundaries.map { b in
                .object(JSONObject([("before", str(b.before)), ("after", str(b.after)),
                                    ("suggestions", .array(b.suggestions.map(str))), ("forced", .bool(b.forced))]))
            })),
            ("visits", .object(visitsJSON)), ("trips", .array(tripsJSON.map { .object($0) })),
        ])
        do throws(ListProblem) { return try make(fields) } catch { throw .invalid(error.message) }
    }

    static func listedRun(_ run: Run, _ name: String, _ grade: EvidenceGrade) -> ListedRun {
        let a = run.shots[0].shot, b = run.shots[run.shots.count - 1].shot
        return ListedRun(region: run.region, name: name, first: run.first, last: run.last, days: run.days,
                         silent: run.silent, photos: run.shots.count, firstPhoto: PhotoTime(at: a.taken, zone: a.zone ?? 0),
                         lastPhoto: PhotoTime(at: b.taken, zone: b.zone ?? 0), start: run.start, end: run.end,
                         evidence: grade, flags: run.flags, reasons: run.reasons, statusText: str(run.status.rawValue),
                         flight: run.flight, flightPhotos: run.flightPhotos, jump: run.jump, jumpPhotos: run.jumpPhotos,
                         includable: run.includable, glasses: run.shots.filter { $0.shot.origin == .glasses }.count)
    }

    // MARK: the page, and what came back from it

    static let notInWords: [ClosedRange<UInt32>] = [0x00...0x1F, 0x7F...0x9F, 0x61C...0x61C, 0x200E...0x200F,
                                                     0x2028...0x202E, 0x2066...0x2069, 0xD800...0xDFFF]
    static let controls: [ClosedRange<UInt32>] = [0x00...0x1F, 0x7F...0x9F, 0x61C...0x61C, 0x200E...0x200F,
                                                  0x202A...0x202E, 0x2066...0x2069]
    static let quality = ["no visit", "transit", "minimal visit", "good visit", "worked here", "lived here", "travelguru"]

    /// The data `render_page` fills `trips_page.html` with: the stored list, and what the
    /// page must not have a second copy of.
    public func pageData() throws -> JSONValue {
        func ranges(_ rs: [ClosedRange<UInt32>]) -> JSONValue {
            .array(rs.map { .array([.int(Int($0.lowerBound)), .int(Int($0.upperBound))]) })
        }
        let page = JSONObject([
            ("quality", .object(JSONObject((1...6).map { (String($0), Self.str(Self.quality[$0])) }))),
            ("no_visit", Self.str(Self.quality[0])), ("marks_from", .int(2)), ("max_words", .int(Self.maxWords)),
            ("controls", .array(Self.controls.flatMap { $0 }.map { .int(Int($0)) })),
            ("refused", ranges(Self.notInWords)), ("blank", ranges(Trips.saysNothing)),
            ("over", .object(JSONObject(runs.map { run in
                (run.id, .array(trips.indices.filter { Self.over(trips[$0], run) }.map { .int($0) }))
            }))),
        ])
        var o = try stored()
        o["page"] = .object(page)
        return .object(o)
    }

    /// `escape_data` of `pageData()`: what goes between the halves of the template.
    public func pageDataText() throws -> String {
        var out = ""
        for u in String(decoding: try Manifest.canonical(try pageData()), as: UTF8.self).unicodeScalars {
            switch u.value {
            case 0x3C, 0x3E, 0x26, 0x2028, 0x2029: out += String(format: "\\u%04x", u.value)
            default: out.unicodeScalars.append(u)
            }
        }
        return out
    }

    /// `render_page`: `template` (`trips_page.html`) with the data in place of its marker.
    public func renderPage(template: String) throws -> String {
        let halves = template.components(separatedBy: "__DATA__")
        guard halves.count == 2 else { throw TripsError(type: "ValueError", message: "not the page's template") }
        return halves[0] + (try pageDataText()) + halves[1]
    }

    /// `words_problem`: why these words of the owner cannot be taken, or nil.
    public static func wordsProblem(_ text: JSONString) -> String? {
        let cps = text.codePointArray
        if cps.count > maxWords { return "too long: \(cps.count) of \(maxWords) characters" }
        if cps.contains(where: { c in notInWords.contains { $0.contains(c) } }) {
            return "they have a line break or another control character in them"
        }
        if !Trips.says(text) { return "there is nothing that can be read in them" }
        return nil
    }

    /// `said_problem`: why this reply of the owner cannot be kept, or nil.
    public static func saidProblem(_ value: JSONValue) -> String? {
        guard case .string(let text) = value else { return "it is not text" }
        let cps = text.codePointArray
        if cps.count > maxSaid { return "too long: \(cps.count) of \(maxSaid) characters" }
        if cps.contains(where: { c in ![0x0A, 0x0D, 0x09].contains(c) && notInWords.contains { $0.contains(c) } }) {
            return "it has a control character in it"
        }
        if !Trips.says(text) { return "there is nothing that can be read in it" }
        return nil
    }

    /// `in_view`: the runs and boundaries the page shows, and so can answer.
    public func inView() -> (runs: [ListedRun], boundaries: [Boundary]) {
        let focus = Self.arr(params["focus"] ?? .array([])).compactMap { v -> Int? in if case .int(let n) = v { return n } else { return nil } }
        if focus.isEmpty { return (runs, boundaries) }
        let shown = Set(Trips.inFocus(runs, boundaries, Set(focus)).flatMap { $0 })
        return (runs.indices.filter { shown.contains($0) }.map { runs[$0] },
                boundaries.indices.filter { shown.contains($0) && shown.contains($0 + 1) }.map { boundaries[$0] })
    }

    static let takes: [RunStatus: [String]] = [
        .offered: ["1", "2", "3", "4", "5", "6", "?", "no"], .held: ["1", "2", "3", "4", "5", "6", "?", "no"],
        .fixed: ["no"], .there: [], .home: [],
    ]

    /// `read_answers`: what the owner answered about this list, and the sha256 of the bytes.
    public func readAnswers(_ data: [UInt8], path: String) throws(TripsError) -> (answers: JSONObject, sha256: String) {
        if data.count > Self.maxAnswersBytes {
            throw .invalid("\(path): over \(Self.maxAnswersBytes / 1_000_000) MB, which is no answers file")
        }
        let raw: JSONValue
        do { raw = try Manifest.jsonOf(data, path: path, what: "answers file") } catch { throw .invalid(error.description) }
        do throws(ListProblem) {
            let o = try L.fields(raw, ["format", "account", "manifest", "runs", "cuts"], "the answers file",
                                 optional: ["via", "said"])
            if o["format"]! != .int(Self.answersFormat) {
                throw ListProblem("format \(Py.r(o["format"]!)) is not \(Self.answersFormat), the one this reads")
            }
            if o["account"]! != .int(account) {
                throw ListProblem("these are answers for account \(Py.r(o["account"]!)), and the list is for account "
                    + "\(account)")
            }
            let sha: String
            do { sha = try sha256() } catch { throw ListProblem("\(error)") }
            if o["manifest"]! != Self.str(sha) {
                throw ListProblem("these are answers to another list than this one; open the page that was made with "
                    + "this list, and answer that")
            }
            let (runsIn, cutsIn) = inView()
            let runs = try Self.readEach(o["runs"]!, "runs", known: Set(runsIn.map(\.id)),
                                         hidden: Set(self.runs.map(\.id))) { key, value, what throws(ListProblem) in
                try Self.runAnswer(runsIn.first { $0.id == key }!, value, what)
            }
            let cuts = try Self.readEach(o["cuts"]!, "cuts", known: Set(cutsIn.map(\.id)),
                                         hidden: Set(boundaries.map(\.id))) { key, value, what throws(ListProblem) in
                try Self.cut(cutsIn.first { $0.id == key }!, value, what)
            }
            if let v = o["via"], !Self.via.contains(where: { Py.eq(v, Self.str($0)) }) {
                throw ListProblem("via must be one of page, chat, not \(Py.r(v))")
            }
            let said = try Self.saidOf(o["said"] ?? .array([]), runs: runs, cuts: cuts)
            var out = JSONObject([("runs", .object(runs)), ("cuts", .object(cuts))])
            if !said.entries.isEmpty { out["said"] = .object(said) }
            return (out, Digest.sha256Hex(data))
        } catch {
            throw .invalid("\(path): \(error.message)")
        }
    }

    static func readEach(_ raw: JSONValue, _ what: String, known: Set<String>, hidden: Set<String>,
                         _ read: (String, JSONValue, String) throws(ListProblem) -> JSONValue) throws(ListProblem) -> JSONObject
    {
        guard case .object(let o) = raw else { throw ListProblem("\(what) must be an object, not \(Py.r(raw))") }
        for e in o.entries {
            let key = Py.text(e.key)
            if hidden.contains(key) && !known.contains(key) {
                throw ListProblem("\(what): \(Py.r(.string(e.key))) is not shown on this list, which is focused on the "
                    + "regions you named, so it takes no answer")
            }
            if !known.contains(key) { throw ListProblem("\(what): \(Py.r(.string(e.key))) is not on this list") }
        }
        var out = JSONObject()
        for e in o.entries { out[e.key] = try read(Py.text(e.key), e.value, "\(what): \(Py.text(e.key))") }
        return out
    }

    static func runAnswer(_ run: ListedRun, _ row: JSONValue, _ what: String) throws(ListProblem) -> JSONValue {
        let o = try L.fields(row, [], what, optional: ["a", "words", "out", "in"])
        let takes = Self.takes[run.status]!
        if o.entries.isEmpty { throw ListProblem("\(what) says nothing; an answer that was not given is not there") }
        if takes.isEmpty {
            throw ListProblem("\(what) takes no answer, for it is \(run.status == .home ? "home" : "on the profile already")")
        }
        if let a = o["a"] {
            guard case .string(let s) = a, takes.contains(Py.text(s)) else {
                throw ListProblem("\(what) must be one of \(takes.joined(separator: ", ")), not \(Py.r(a))")
            }
        }
        if let w = o["words"] {
            if run.status != .held { throw ListProblem("\(what) takes no words") }
            guard case .string(let words) = w else { throw ListProblem("\(what): the words are not text") }
            if let problem = wordsProblem(words) { throw ListProblem("\(what): the words cannot be taken: \(problem)") }
        }
        let open = run.status == .offered || run.status == .held
        if let v = o["out"], !open || !Trips.someOf(v, run.flight) {
            throw ListProblem("\(what): out must be some of its flight days, in order, where it takes a quality, not "
                + Py.r(v))
        }
        if let v = o["in"], !open || !Trips.someOf(v, run.includable) {
            throw ListProblem("\(what): in must be some of the days that it may include, in order, where it takes a "
                + "quality, not \(Py.r(v))")
        }
        return row
    }

    static func cut(_ edge: Boundary, _ value: JSONValue, _ what: String) throws(ListProblem) -> JSONValue {
        if edge.forced { throw ListProblem("\(what) is forced, and takes no answer") }
        guard Py.eq(value, str("cut")) || Py.eq(value, str("same")), case .string = value else {
            throw ListProblem("\(what) must be cut or same, not \(Py.r(value))")
        }
        return value
    }

    static func saidOf(_ raw: JSONValue, runs: JSONObject, cuts: JSONObject) throws(ListProblem) -> JSONObject {
        guard case .array(let rows) = raw else { throw ListProblem("said must be a list, not \(Py.r(raw))") }
        var out = JSONObject()
        for (n, row) in rows.enumerated() {
            let what = "said[\(n)]"
            let o = try L.fields(row, ["text"], what, optional: ["runs", "cuts"])
            if let problem = saidProblem(o["text"]!) { throw ListProblem("\(what): the reply cannot be kept: \(problem)") }
            var named: [JSONValue] = []
            for (kind, known) in [("runs", runs), ("cuts", cuts)] {
                let idsValue = o[kind] ?? .array([])
                guard case .array(let ids) = idsValue, Set(ids.map { Py.str($0) }).count == ids.count else {
                    throw ListProblem("\(what).\(kind) must be a list of ids, each once")
                }
                for key in ids {
                    guard case .string(let k) = key, known[k] != nil else {
                        throw ListProblem("\(what).\(kind): \(Py.r(key)) has no answer in this file")
                    }
                }
                named += ids
            }
            if named.isEmpty { throw ListProblem("\(what) answers nothing in this file") }
            for key in named {
                guard case .string(let k) = key else { continue }
                var list: [JSONValue] = []
                if case .array(let was)? = out[k] { list = was }
                out[k] = .array(list + [o["text"]!])
            }
        }
        return out
    }
}

/// The readers of `plan/manifest.py` that a list's every field goes through, in its words.
enum L {
    static func fields(_ row: JSONValue, _ wanted: [String], _ what: String, optional: [String] = [])
        throws(ListProblem) -> JSONObject
    {
        guard case .object(let o) = row else { throw ListProblem("\(what) must be an object, not \(Py.r(row))") }
        for name in wanted where o[name] == nil { throw ListProblem("\(what) has no '\(name)'") }
        for e in o.entries where !(wanted + optional).contains(where: { JSONString($0) == e.key }) {
            throw ListProblem("\(what) has a field \(Py.r(.string(e.key))), which this version does not know")
        }
        return o
    }

    static func whole(_ v: JSONValue, _ what: String, low: Int? = nil) throws(ListProblem) -> Int {
        if case .int(let n) = v, n.magnitude < (1 << 53), low.map({ n >= $0 }) ?? true { return n }
        let least = low.map { " of \($0) or more" } ?? ""
        throw ListProblem("\(what) must be a whole number\(least), not \(Py.r(v))")
    }

    static func number(_ v: JSONValue, _ what: String, low: Double = 0, high: Double = .infinity)
        throws(ListProblem) -> Double
    {
        var x: Double?
        switch v {
        case .int(let n): x = Double(n)
        case .bigInt(let s): x = Double(s) ?? .infinity
        case .double(let d): x = d
        default: x = nil
        }
        if let x, x.isFinite, low <= x, x <= high { return x + 0.0 }
        throw ListProblem("\(what) must be a number from \(general(low)) to \(general(high)), not \(Py.r(v))")
    }

    /// `text`: what UTF-8 cannot hold, half a surrogate pair, replaced.
    static func text(_ v: JSONValue, _ what: String) throws(ListProblem) -> String {
        guard case .string(let s) = v else { throw ListProblem("\(what) must be text, not \(Py.r(v))") }
        var out = String.UnicodeScalarView()
        for c in s.codePointArray { out.append(Unicode.Scalar(c) ?? "\u{FFFD}") }
        return String(out)
    }

    static func flag(_ v: JSONValue, _ what: String) throws(ListProblem) -> Bool {
        guard case .bool(let b) = v else { throw ListProblem("\(what) must be true or false, not \(Py.r(v))") }
        return b
    }

    static func listed(_ v: JSONValue, _ what: String) throws(ListProblem) -> [JSONValue] {
        guard case .array(let a) = v else { throw ListProblem("\(what) must be a list, not \(Py.r(v))") }
        return a
    }

    static func date(_ v: JSONValue, _ what: String) throws(ListProblem) -> Day {
        switch Validate.parseWhen(v) {
        case .failure(let e): throw ListProblem("\(what): \(e.message)")
        case .success(.date(let d)?): return d
        default: throw ListProblem("\(what): \(Py.r(v)) is not YYYY-MM-DD")
        }
    }
}
