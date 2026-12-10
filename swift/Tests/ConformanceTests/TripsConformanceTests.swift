import Foundation
import Testing
@testable import WanderGeo
@testable import WanderModel
@testable import WanderReview

// `trips` fixtures: `plan/trips.py` replayed through WanderReview.

private func day(_ v: JSONValue?) -> Day? { text(v).map { try! Day.fromisoformat(JSONString($0)) } }
private func days(_ v: JSONValue?) -> [Day] { array(v).map { day($0)! } }
private func dayJSON(_ d: Day) -> JSONValue { str(d.description) }

private func obs(_ v: JSONValue?) -> [Obs] {
    let rows = array(v)
    let shots = graded(.array(rows.map { obj($0)["shot"]! }))
    return zip(rows, shots).map { row, shot in
        let p = array(obj(row)["place"])
        return Obs(shot, Place(int(p[0]), PlaceState(rawValue: text(p[1])!)!))
    }
}

private func obsJSON(_ obs: [Obs]) -> JSONValue {
    let shots = array(gradedJSON(obs.map(\.shot)))
    return .array(zip(obs, shots).map { o, s in
        .object(JSONObject([("shot", s), ("place", .array([o.place.region.map { .int($0) } ?? .null,
                                                           str(o.place.state.rawValue)]))]))
    })
}

private func run(_ v: JSONValue) -> Run {
    let r = obj(v)
    return Run(region: int(r["region"])!, first: day(r["first"])!, last: day(r["last"])!, days: days(r["days"]),
               silent: days(r["silent"]), shots: obs(r["shots"]), reasons: array(r["reasons"]).map { text($0)! },
               flags: array(r["flags"]).map { text($0)! }, status: RunStatus(rawValue: text(r["status"])!)!,
               flight: days(r["flight"]), flightPhotos: array(r["flight_photos"]).map { array($0).map { int($0)! } },
               jump: days(r["jump"]), jumpPhotos: array(r["jump_photos"]).map { int($0)! },
               includable: days(r["includable"]))
}

private func runJSON(_ r: Run) -> JSONValue {
    .object(JSONObject([
        ("region", .int(r.region)), ("first", dayJSON(r.first)), ("last", dayJSON(r.last)),
        ("days", .array(r.days.map(dayJSON))), ("silent", .array(r.silent.map(dayJSON))),
        ("shots", obsJSON(r.shots)), ("reasons", .array(r.reasons.map(str))), ("flags", .array(r.flags.map(str))),
        ("status", str(r.status.rawValue)), ("flight", .array(r.flight.map(dayJSON))),
        ("flight_photos", .array(r.flightPhotos.map { .array($0.map { .int($0) }) })),
        ("jump", .array(r.jump.map(dayJSON))), ("jump_photos", .array(r.jumpPhotos.map { .int($0) })),
        ("includable", .array(r.includable.map(dayJSON))),
    ]))
}

private struct Listed: AnyRun {
    let region: Int
    let first: Day, last: Day
    let days: [Day], flight: [Day], includable: [Day]
    let reasons: [String]
    let status: RunStatus
    let id: String
    let start: Moment, end: Moment
}

private func anyRuns(_ v: JSONValue?) -> [any AnyRun] {
    array(v).map { row in
        let r = obj(row)
        return Listed(region: int(r["region"])!, first: day(r["first"])!, last: day(r["last"])!, days: days(r["days"]),
                      flight: days(r["flight"]), includable: days(r["includable"]),
                      reasons: array(r["reasons"]).map { text($0)! }, status: RunStatus(rawValue: text(r["status"])!)!,
                      id: text(r["id"])!, start: moment(r["start"])!, end: moment(r["end"])!)
    }
}

private func visits(_ v: JSONValue?) -> [Int: [Visit]] {
    func end(_ v: JSONValue?) -> VisitEnd {
        guard let t = text(v) else { return .absent }
        return t.count == 4 ? .year(Int(t)!) : .day(try! Day.fromisoformat(JSONString(t)))
    }
    var out: [Int: [Visit]] = [:]
    for pair in array(v) {
        let p = array(pair)
        out[int(p[0])!] = array(p[1]).map { row in
            let r = obj(row)
            return Visit(id: VisitID(raw: int(r["id"])!), region: RegionID(raw: int(r["region"])!),
                         from: end(r["date_from"]), to: end(r["date_to"]),
                         quality: StoredQuality(raw: int(r["quality"])!), trip: int(r["trip_id"]).map(TripID.init(raw:)))
        }
    }
    return out
}

private func homes(_ v: JSONValue?) -> [Home] {
    array(v).map { let h = array($0); return Home(region: int(h[0])!, first: day(h[1]), last: day(h[2])) }
}

private func track(_ v: JSONValue?) -> [TrackRow] {
    array(v).map { let r = array($0); return TrackRow(day(r[0])!, int(r[1])) }
}

private func bounds(_ v: JSONValue?) -> [Boundary] {
    array(v).map { row in
        let b = obj(row)
        return Boundary(before: text(b["before"])!, after: text(b["after"])!,
                        suggestions: array(b["suggestions"]).map { text($0)! }, forced: b["forced"] == .bool(true))
    }
}

private func boundsJSON(_ bs: [Boundary]) -> JSONValue {
    .array(bs.map { b in
        .object(JSONObject([("before", str(b.before)), ("after", str(b.after)),
                            ("suggestions", .array(b.suggestions.map(str))), ("forced", .bool(b.forced))]))
    })
}

private func assets(_ v: JSONValue?) -> [String: PhotoAsset]? {
    guard case .array(let rows)? = v else { return nil }
    var out: [String: PhotoAsset] = [:]
    for row in rows {
        let r = obj(row)
        out[text(r["uuid"])!] = PhotoAsset(
            id: text(r["uuid"])!, taken: moment(r["taken"])!, takenUTC: nil, zone: nil, lat: number(r["lat"])!,
            lon: number(r["lon"])!, origin: .unknown, originalName: text(r["original_name"])!,
            place: text(r["place"])!, selfie: r["selfie"] == .bool(true), favorite: r["favorite"] == .bool(true),
            video: r["video"] == .bool(true), directory: text(r["directory"])!, filename: text(r["filename"])!)
    }
    return out
}

private func unwrapped<T>(_ body: () throws(TripsError) -> T) -> Result<T, TripsError> {
    do { return .success(try body()) } catch { return .failure(error) }
}

@Test func tripsAreFoundJudgedAndGroupedAsPythonDoes() async throws {
    var m = Mismatches("trips")
    var seen: [String: Int] = [:]
    for row in try rows("trips") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        let since = day(input["since"]), until = day(input["until"])
        var result: Result<JSONValue, TripsError>
        switch fn {
        case "place":
            var answers: [String: Resolution] = [:]
            for a in array(input["answers"]) {
                let p = array(a), r = obj(p[2])
                answers["\(number(p[0])!) \(number(p[1])!)"] = Resolution(
                    lat: number(p[0])!, lon: number(p[1])!, region: int(r["region"]),
                    method: ResolutionMethod(rawValue: text(r["method"])!),
                    distanceDeg: number(r["distance_deg"])!, stale: r["stale"] == .bool(true))
            }
            // The eight points around come from libm: equal here, and to the last bit or so
            // elsewhere, so a recorded answer is found by the nearest point to it.
            let keys = array(input["answers"]).map { (number(array($0)[0])!, number(array($0)[1])!) }
            let p = await Trips.place({ (y: Double, x: Double) async -> Resolution in
                if let a = answers["\(y) \(x)"] { return a }
                let k = keys.min { abs($0.0 - y) + abs($0.1 - x) < abs($1.0 - y) + abs($1.1 - x) }!
                return answers["\(k.0) \(k.1)"]!
            }, lat: number(input["lat"])!, lon: number(input["lon"])!)
            result = .success(.array([p.region.map { .int($0) } ?? .null, str(p.state.rawValue)]))
        case "against_camera_in":
            result = .success(obsJSON(Trips.againstCameraIn(obs(input["obs"]), fastKmh: number(input["fast_kmh"])!)))
        case "find_runs":
            guard let gap = int(input["gap_days"]), input["gap_days"] != .bool(true), input["gap_days"] != .bool(false)
            else {
                m.check(out["error"] != nil, "find_runs: gap_days \(Py.r(input["gap_days"]!)) was read by Python")
                continue
            }
            result = unwrapped { () throws(TripsError) in
                .array(try Trips.findRuns(obs(input["obs"]), gapDays: gap, track: track(input["track"]),
                                          flightDays: input["flight_days"] == .bool(true),
                                          unplaced: days(input["unplaced"])).map(runJSON))
            }
        case "judge":
            result = unwrapped { () throws(TripsError) in
                .array(try Trips.judge(array(input["runs"]).map(run), obs(input["obs"]), visits: visits(input["visits"]),
                                       since: since, until: until, track: track(input["track"]),
                                       assets: assets(input["assets"]), home: homes(input["home"])).map(runJSON))
            }
        case "boundaries":
            result = .success(boundsJSON(Trips.boundaries(array(input["runs"]).map(run), gapDays: int(input["gap_days"])!,
                                                          obs: obs(input["obs"]), fastKmh: number(input["fast_kmh"]))))
        case "group":
            result = unwrapped { () throws(TripsError) in
                let (drafts, notMade) = try Trips.group(anyRuns(input["runs"]), bounds(input["boundaries"]),
                                                        obj(input["answers"]))
                return .object(JSONObject([
                    ("drafts", .array(drafts.map { d in
                        .object(JSONObject([
                            ("rows", .array(d.rows.map { r in
                                .object(JSONObject([("run", str(r.run.id)), ("quality", .int(r.quality)),
                                                    ("words", str(r.words)), ("first", dayJSON(r.first)),
                                                    ("last", dayJSON(r.last))]))
                            })),
                            ("date_from", dayJSON(d.dateFrom)), ("date_to", dayJSON(d.dateTo)),
                            ("members", .array(d.members.map(str))),
                        ]))
                    })),
                    ("not_made", .array(notMade.map { n in
                        .object(JSONObject([("runs", .array(n.runs.map(str))), ("reasons", .array(n.reasons.map(str)))]))
                    })),
                ]))
            }
        case "stretches":
            result = .success(.array(Trips.stretches(anyRuns(input["runs"]), bounds(input["boundaries"]))
                .map { .array($0.map { .int($0) }) }))
        case "in_focus":
            result = .success(.array(Trips.inFocus(anyRuns(input["runs"]), bounds(input["boundaries"]),
                                                   Set(array(input["focus"]).map { int($0)! }))
                .map { .array($0.map { .int($0) }) }))
        case "sweep":
            result = unwrapped { () throws(TripsError) in
                .array(try Trips.sweep(obs(input["obs"]), visits: visits(input["visits"]), since: since, until: until,
                                       track: track(input["track"]), gaps: array(input["gaps"]).map { int($0)! },
                                       fastKmh: number(input["fast_kmh"]), flightDays: input["flight_days"] == .bool(true),
                                       unplaced: days(input["unplaced"]), home: homes(input["home"]))
                    .map { .array([.int($0.gapDays), .int($0.runs), .int($0.suggested), .int($0.held)]) })
            }
        case "regions_to_read":
            result = unwrapped { () throws(TripsError) in
                .array(try Trips.regionsToRead(obs(input["obs"]), since: since, until: until, track: track(input["track"]),
                                               gaps: array(input["gaps"]).map { int($0)! },
                                               flightDays: input["flight_days"] == .bool(true),
                                               unplaced: days(input["unplaced"])).sorted().map { .int($0) })
            }
        default:
            m.check(false, "a function the Swift suite does not know: \(fn)")
            continue
        }
        let label = "\(fn) \(Py.r(row["in"]!).prefix(200))"
        switch (result, out["value"]) {
        case (.success(let got), let want?):
            m.check(sameValue(got, want), "\(label):\n\(Py.r(got).prefix(1500))\nvs\n\(Py.r(want).prefix(1500))")
        case (.failure(let e), nil):
            let accidental = out["accidental"] == .bool(true)
            m.check(accidental || (text(out["error"]) == e.type && text(out["message"]) == e.message),
                    "\(label): \(e.type): \(e.message) vs \(Py.r(row["out"]!))")
        case (.success(let got), nil):
            m.check(false, "\(label): Python raised \(Py.r(row["out"]!)), Swift gave \(Py.r(got).prefix(300))")
        case (.failure(let e), _?):
            m.check(false, "\(label): Swift raised \(e.type): \(e.message), Python answered")
        }
    }
    m.report()
    for fn in ["place", "against_camera_in", "find_runs", "judge", "boundaries", "group", "stretches",
               "in_focus", "sweep", "regions_to_read"]
    {
        #expect(seen[fn, default: 0] > 0, "no fixture of \(fn)")
    }
}
