import Foundation
import WanderModel

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

// `plan/trip_ask.py` and `plan/series_ask.py`: the questions of a list in a conversation, and
// the owner's replies to them written into the answers file the page saves, each reply kept
// verbatim beside the answers taken from it. Nothing here reads the profile, sends anything
// or answers: `record` takes answers somebody gives it (AGENTS.md rule 7).

public enum TripAsk {
    static func str(_ s: String) -> JSONValue { .string(JSONString(s)) }

    /// `questions`: what still takes an answer, by the group it is in, and what was answered.
    public static func questions(_ list: TripList, answers: JSONObject? = nil) throws -> JSONValue {
        let answers = answers ?? JSONObject([("runs", .object(JSONObject())), ("cuts", .object(JSONObject()))])
        let runAnswers = obj(answers["runs"]), cutAnswers = obj(answers["cuts"])
        let focus = TripList.arr(list.params["focus"] ?? .array([])).compactMap { v -> Int? in
            if case .int(let n) = v { return n } else { return nil }
        }
        let parts = focus.isEmpty ? Trips.stretches(list.runs, list.boundaries)
            : Trips.inFocus(list.runs, list.boundaries, Set(focus))
        let (shownRuns, shownCuts) = list.inView()
        let openCuts = shownCuts.filter { !$0.forced && cutAnswers[$0.id] == nil }
        var groups: [JSONValue] = []
        for part in parts {
            let members = part.map { list.runs[$0] }
            let ids = Set(members.map(\.id))
            var runs: [JSONValue] = []
            for r in members {
                let row = obj(runAnswers[r.id])
                let lack = missing(r, row)
                if !TripList.takes[r.status]!.isEmpty && !lack.isEmpty {
                    var o = run(r, list)
                    o["missing"] = .array(lack.map(str))
                    o["answer"] = .object(row)
                    runs.append(.object(o))
                }
            }
            let cuts: [JSONValue] = openCuts.filter { ids.contains($0.after) }.map { b in
                var o = cut(b)
                o["between_groups"] = .bool(!ids.contains(b.before))
                return .object(o)
            }
            if !runs.isEmpty || !cuts.isEmpty {
                groups.append(.object(JSONObject([
                    ("first", str("\(members[0].first)")), ("last", str("\(members[members.count - 1].last)")),
                    ("runs", .array(runs)), ("cuts", .array(cuts)),
                    ("also", .array(members.filter { TripList.takes[$0.status]!.isEmpty }.map { .object(also($0)) })),
                ])))
            }
        }
        let notRead = list.notRead
        let doneRuns = shownRuns.filter { r in runAnswers[r.id].map { missing(r, obj($0)).isEmpty } ?? false }.count
        return .object(JSONObject([
            ("list", str(try list.sha256())), ("account", .int(list.account)),
            ("complete", .bool(notRead.tiles == 0 && notRead.photos == 0 && notRead.rows == 0)),
            ("not_read", .object(JSONObject([("tiles", .int(notRead.tiles)), ("photos", .int(notRead.photos)),
                                             ("track_rows", .int(notRead.rows))]))),
            ("shown", .int(shownRuns.count)), ("groups", .array(groups)),
            ("answered", .object(JSONObject([("runs", .object(runAnswers)), ("cuts", .object(cutAnswers))]))),
            ("done", .object(JSONObject([("runs", .int(doneRuns)),
                                         ("cuts", .int(shownCuts.filter { cutAnswers[$0.id] != nil }.count))]))),
            ("quality", .object(JSONObject((1...6).map { (String($0), str(TripList.quality[$0])) }))),
            ("marks_from", .int(2)),
        ]))
    }

    static func obj(_ v: JSONValue?) -> JSONObject { if case .object(let o)? = v { return o } else { return JSONObject() } }

    /// `missing`: what an answer to `run` still lacks for `group`.
    public static func missing(_ run: ListedRun, _ row: JSONObject) -> [String] {
        guard let a = row["a"], a != .null else { return ["answer"] }
        if Py.eq(a, str("no")) || Py.eq(a, str("?")) { return [] }
        var words = JSONString("")
        if case .string(let w)? = row["words"] { words = w }
        if run.status == .held && !Trips.says(words) && !(Py.eq(a, str(Trips.one)) && Trips.oneWillDo(run)) {
            return ["words"]
        }
        return []
    }

    static func run(_ r: ListedRun, _ list: TripList) -> JSONObject {
        let takes = TripList.takes[r.status]!.sorted { a, b in
            let (da, db) = (a.allSatisfy(\.isNumber), b.allSatisfy(\.isNumber))
            return da != db ? da : Evidence.codePointLess(a, b)
        }
        return JSONObject([
            ("id", str(r.id)), ("region", .int(r.region)), ("name", str(r.name)), ("status", str(r.status.rawValue)),
            ("first", str("\(r.first)")), ("last", str("\(r.last)")), ("days", .int(r.days.count)),
            ("silent", .array(r.silent.map { str("\($0)") })), ("photos", .int(r.photos)), ("glasses", .int(r.glasses)),
            ("glasses_words", str(r.glassesWords)), ("first_photo", str(clock(r.firstPhoto))),
            ("last_photo", str(clock(r.lastPhoto))), ("evidence", str(r.evidence.rawValue)),
            ("flags", .array(r.flags.map(str))), ("reasons", .array(r.reasons.map(str))), ("takes", .array(takes.map(str))),
            ("needs_words", .bool(r.status == .held && !Trips.oneWillDo(r))),
            ("one_needs_no_words", .bool(r.status == .held && Trips.oneWillDo(r))),
            ("flight_days", .array(r.flight.map { str("\($0)") })),
            ("includable_days", .array(r.includable.map { str("\($0)") })),
            ("visits", list.visits[String(r.region)] ?? .array([])),
        ])
    }

    static func also(_ r: ListedRun) -> JSONObject {
        JSONObject([("id", str(r.id)), ("name", str(r.name)), ("status", str(r.status.rawValue)),
                    ("why", .array(Set(r.reasons.map(Trips.kindOf)).sorted(by: Evidence.codePointLess).map(str)))])
    }

    static func cut(_ b: Boundary) -> JSONObject {
        JSONObject([("id", str(b.id)), ("before", str(b.before)), ("after", str(b.after)),
                    ("suggestions", .array(b.suggestions.map(str)))])
    }

    /// `_clock`: a photo's own time and its zone, as `2026-05-01 12:00 (UTC+5:30)`.
    static func clock(_ p: PhotoTime) -> String {
        let minutes = Int((Double(p.zone) / 60).rounded(.toNearestOrEven))
        let (hours, rest) = (abs(minutes) / 60, abs(minutes) % 60)
        let zone = "UTC\(minutes < 0 ? "-" : "+")\(hours)" + (rest != 0 ? String(format: ":%02d", rest) : "")
        let text = "\(p.at)"  // YYYY-MM-DDTHH:MM:SS[.ffffff]
        return text.prefix(10) + " " + text.dropFirst(11).prefix(5) + " (\(zone))"
    }

    /// `record`: answers the owner gave in a conversation, into the answers file at `path`,
    /// with `said` beside every answer taken from it. A field or a cut given as `null` is
    /// cleared, only with `replace`; a run left with no field is no answer, and every reply
    /// stays, the one that cleared it too. Returns the answers in it now.
    public static func record(path: String, list: TripList, said: JSONValue, runs: [(String, JSONObject)],
                              cuts: [(String, JSONValue)], replace: Bool = false) throws(TripsError) -> JSONObject
    {
        if let problem = Said.problem(said) { throw .invalid("the owner's reply cannot be kept: \(problem)") }
        if runs.isEmpty && cuts.isEmpty { throw .invalid("nothing to record: name a run or a cut that the reply answers") }
        let sha: String
        do { sha = try list.sha256() } catch { throw TripsError(type: "ValueError", message: "\(error)") }
        let empty = JSONObject([("format", .int(TripList.answersFormat)), ("account", .int(list.account)),
                                ("manifest", str(sha)), ("runs", .object(JSONObject())), ("cuts", .object(JSONObject()))])
        return try AnswersFile.update(path: path, empty: empty, change: { (raw: inout JSONObject) throws(TripsError) in
            var allRuns = obj(raw["runs"])
            for (key, value) in runs {
                var row = obj(allRuns[key])
                for e in value.entries {
                    let field = Py.text(e.key)
                    var new = e.value
                    if new == .null {
                        if !replace {
                            throw .invalid("runs: \(Py.r(str(key))): \(field) is cleared only with --replace, as a "
                                + "change of mind")
                        }
                        row[field] = nil
                        continue
                    }
                    if ["out", "in"].contains(field), let was = row[field], !replace {
                        var days = Set<String>()
                        for case .string(let d) in TripList.arr(was) + TripList.arr(new) { days.insert(Py.text(d)) }
                        new = .array(days.sorted(by: Evidence.codePointLess).map(str))
                    } else if let was = row[field], !Py.eq(was, new), !replace {
                        throw .invalid("runs: \(Py.r(str(key))) has \(field) \(Py.r(was)) already; --replace if the "
                            + "owner changed it")
                    }
                    row[field] = new
                }
                allRuns[key] = row.count == 0 ? nil : .object(row)
            }
            raw["runs"] = .object(allRuns)
            var allCuts = obj(raw["cuts"])
            for (key, value) in cuts {
                if value == .null {
                    if !replace {
                        throw .invalid("cuts: \(Py.r(str(key))) is cleared only with --replace, as a change of mind")
                    }
                    allCuts[key] = nil
                    continue
                }
                if let was = allCuts[key], !Py.eq(was, value), !replace {
                    throw .invalid("cuts: \(Py.r(str(key))) is \(Py.r(was)) already; --replace if the owner changed it")
                }
                allCuts[key] = value
            }
            raw["cuts"] = .object(allCuts)
            var entry = JSONObject([("text", said)])
            if !runs.isEmpty { entry["runs"] = .array(runs.map { str($0.0) }) }
            if !cuts.isEmpty { entry["cuts"] = .array(cuts.map { str($0.0) }) }
            raw["said"] = .array(TripList.arr(raw["said"] ?? .array([])) + [.object(entry)])
        }, check: { (data: [UInt8]) throws(TripsError) -> JSONObject in
            try list.readAnswers(data, path: path).answers
        })
    }

    /// `pairs`: `ID=VALUE` as the command line gives them, each id once.
    public static func pairs(_ specs: [String], what: String) throws(TripsError) -> [(String, String)] {
        var out: [(String, String)] = []
        for spec in specs {
            guard let eq = spec.firstIndex(of: "="), eq != spec.startIndex, spec.index(after: eq) != spec.endIndex else {
                throw .invalid("\(Py.r(str(spec))) is not ID=\(what)")
            }
            let key = String(spec[..<eq]), value = String(spec[spec.index(after: eq)...])
            if out.contains(where: { $0.0 == key }) { throw .invalid("\(Py.r(str(key))) is given twice; give it once") }
            out.append((key, value))
        }
        return out
    }

    /// `days_of`: `ID=DAY` pairs, by run id, each day once and in order.
    public static func daysOf(_ specs: [String]) throws(TripsError) -> [(String, [String])] {
        var out: [(String, [String])] = []
        for spec in specs {
            guard let eq = spec.firstIndex(of: "="), eq != spec.startIndex, spec.index(after: eq) != spec.endIndex else {
                throw .invalid("\(Py.r(str(spec))) is not ID=YYYY-MM-DD")
            }
            let key = String(spec[..<eq]), d = String(spec[spec.index(after: eq)...])
            if let i = out.firstIndex(where: { $0.0 == key }) {
                if out[i].1.contains(d) { throw .invalid("\(Py.r(str(key))): \(Py.r(str(d))) is given twice") }
                out[i].1.append(d)
            } else {
                out.append((key, [d]))
            }
        }
        return out.map { ($0.0, $0.1.sorted(by: Evidence.codePointLess)) }
    }
}

public enum SeriesAsk {
    public static let says = [("y", "I was there"), ("n", "I was not there"), ("q", "I don't remember")]

    /// `questions`: the items that take an answer, by series in the list's order.
    public static func questions(_ list: SeriesList, answers: [SeriesObjectKey: String]? = nil, series: Int? = nil) -> JSONValue {
        let answers = answers ?? [:]
        var order: [Int] = []
        var by: [Int: (name: String, items: [JSONValue])] = [:]
        for c in Evidence.stableSorted(list.candidates, by: SeriesCandidates.rankLess) {
            if let series, c.series != series { continue }
            if answers[SeriesObjectKey(series: c.series, item: c.item)] != nil { continue }
            if by[c.series] == nil {
                order.append(c.series)
                by[c.series] = (c.seriesName, [])
            }
            let marks = [("conflict", c.conflict), ("one spot", c.oneSpot), ("thin", c.thin)].filter(\.1).map(\.0)
            by[c.series]!.items.append(.object(JSONObject([
                ("id", TripAsk.str(SeriesList.key(c))), ("item", .int(c.item)), ("name", TripAsk.str(c.name)),
                ("km", .double(c.km)), ("at", TripAsk.str(String("\(c.at)".prefix(16)))), ("photos", .int(c.photos)),
                ("days", .int(c.days)), ("origins", .array(c.origins.map(TripAsk.str))), ("fast_near", .int(c.fastNear)),
                ("marks", .array(marks.map(TripAsk.str))),
            ])))
        }
        let unread = TripList.int(list.coverage["tiles_unread"])
        return .object(JSONObject([
            ("list", TripAsk.str(list.sha256)), ("account", .int(list.account)), ("complete", .bool(unread == 0)),
            ("tiles_not_read", .int(unread)), ("radius_km", list.params["radius_km"] ?? .null),
            ("answers", .object(JSONObject(says.map { ($0.0, TripAsk.str($0.1)) }))),
            ("answered", .int(answers.keys.filter { series == nil || $0.series == series }.count)),
            ("series", .array(order.map { s in
                .object(JSONObject([("series", .int(s)), ("name", TripAsk.str(by[s]!.name)),
                                    ("airports", .bool(SeriesCandidates.airportSeries.contains(s))),
                                    ("items", .array(by[s]!.items))]))
            })),
        ]))
    }

    /// `record`: the owner's answers from a conversation into the answers file at `path`.
    public static func record(path: String, list: SeriesList, said: JSONValue, items: [(String, JSONValue)],
                              replace: Bool = false) throws(TripsError) -> SeriesAnswers
    {
        if let problem = Said.problem(said) { throw .invalid("the owner's reply cannot be kept: \(problem)") }
        if items.isEmpty { throw .invalid("nothing to record: name an item that the reply answers") }
        let empty = JSONObject([("format", .int(1)), ("account", .int(list.account)),
                                ("manifest", TripAsk.str(list.sha256)), ("answers", .object(JSONObject()))])
        return try AnswersFile.update(path: path, empty: empty, change: { (raw: inout JSONObject) throws(TripsError) in
            var all = TripAsk.obj(raw["answers"])
            for (key, value) in items {
                if value == .null {
                    if !replace {
                        throw .invalid("\(Py.r(TripAsk.str(key))) is cleared only with --replace, as a change of mind")
                    }
                    all[key] = nil
                    continue
                }
                if let old = all[key], old != .null, !Py.eq(old, value), !replace {
                    throw .invalid("\(Py.r(TripAsk.str(key))) is answered already (\(Py.r(old))); --replace if the "
                        + "owner changed it")
                }
                all[key] = value
            }
            raw["answers"] = .object(all)
            let entry = JSONObject([("text", said), ("items", .array(items.map { TripAsk.str($0.0) }))])
            raw["said"] = .array(TripList.arr(raw["said"] ?? .array([])) + [.object(entry)])
        }, check: { (data: [UInt8]) throws(TripsError) -> SeriesAnswers in
            do throws(PlanLoadError) { return try list.readAnswers(data, path: path) } catch { throw .invalid(error.description) }
        })
    }
}

/// `trip_ask.update_answers`: read the answers file (or `empty`), change it, check it, and put
/// it in place, one writer at a time under a lock beside it; on any failure the old file stays.
public enum AnswersFile {
    public static func update<R>(path: String, empty: JSONObject,
                                 change: (inout JSONObject) throws(TripsError) -> Void,
                                 check: ([UInt8]) throws(TripsError) -> R) throws(TripsError) -> R
    {
        let url = URL(fileURLWithPath: path)
        let dir = url.deletingLastPathComponent().path, name = url.lastPathComponent
        let lockPath = dir + "/." + name + ".lock"
        let fd = open(lockPath, O_WRONLY | O_CREAT | O_APPEND, 0o666)
        if fd < 0 {
            throw .invalid("\(path): no lock can be made beside it: \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            if errno == EWOULDBLOCK { throw .invalid("\(path) is being written by another run; try again") }
            throw .invalid("\(path): the lock cannot be taken: \(String(cString: strerror(errno)))")
        }
        var raw: JSONObject
        if FileManager.default.fileExists(atPath: path) {
            let data = [UInt8](FileManager.default.contents(atPath: path) ?? Data())
            _ = try check(data)  // what is there is a file the plan takes, or nothing goes
            guard case .object(let o)? = try? JSONParser.parse(data) else {
                throw .invalid("\(path): not a readable answers file")
            }
            raw = o
        } else {
            raw = empty
        }
        try change(&raw)
        let bytes: [UInt8]
        do { bytes = try JSONWriter.encode(.object(raw), .answers) } catch {
            throw TripsError(type: "ValueError", message: "\(error)")
        }
        let out = try check(bytes)  // read back as the plan will, before it replaces the file
        let draft = dir + "/." + name + "." + UUID().uuidString + ".draft"
        guard FileManager.default.createFile(atPath: draft, contents: Data(bytes)) else {
            throw .invalid("\(path): cannot write beside it")
        }
        if rename(draft, path) != 0 {
            unlink(draft)
            throw .invalid("\(path): cannot write beside it: \(String(cString: strerror(errno)))")
        }
        return out
    }
}
