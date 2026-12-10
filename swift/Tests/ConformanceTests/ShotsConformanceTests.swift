import Foundation
import Testing
@testable import WanderModel
@testable import WanderReview

// `review_shots` fixtures: the photo grading of `plan/review.py` replayed through
// WanderReview.

private func photos(_ v: JSONValue?) -> [PhotoAsset] {
    array(v).map { row in
        let r = obj(row)
        let importer = text(r["importer"])
        let captured = r["captured"] == .bool(true)
        return PhotoAsset(id: text(r["uuid"])!, taken: moment(r["taken"])!, takenUTC: moment(r["taken_utc"]),
                          zone: int(r["zone"]), lat: number(r["lat"])!, lon: number(r["lon"])!,
                          origin: Origin.of(importer: importer, captured: captured), importer: importer,
                          byCaptureSource: captured && importer == nil)
    }
}

private func graded(_ v: JSONValue?) -> [Shot] {
    array(v).map { row in
        let r = obj(row)
        return Shot(taken: moment(r["taken"])!, takenUTC: moment(r["taken_utc"]), lat: number(r["lat"])!,
                    lon: number(r["lon"])!, origin: Origin(rawValue: text(r["origin"])!)!,
                    kind: ShotKind(rawValue: text(r["kind"])!)!, use: ShotUse(rawValue: text(r["use"])!)!,
                    late: r["late"] == .bool(true), id: text(r["uuid"])!, zone: int(r["zone"]))
    }
}

private func gradedJSON(_ shots: [Shot]) -> JSONValue {
    .array(shots.map { s in
        .object(JSONObject([
            ("taken", str(s.taken.description)), ("taken_utc", s.takenUTC.map { str($0.description) } ?? .null),
            ("lat", .double(s.lat)), ("lon", .double(s.lon)), ("origin", str(s.origin.rawValue)),
            ("kind", str(s.kind.rawValue)), ("use", str(s.use.rawValue)), ("late", .bool(s.late)),
            ("uuid", str(s.id)), ("zone", s.zone.map { .int($0) } ?? .null),
        ]))
    })
}

private func spans(_ v: JSONValue?) -> [Span] {
    array(v).map { row in
        let r = obj(row)
        return Span(first: try! Day.fromisoformat(JSONString(text(r["first"])!)),
                    last: try! Day.fromisoformat(JSONString(text(r["last"])!)),
                    west: number(r["west"])!, south: number(r["south"])!, east: number(r["east"])!,
                    north: number(r["north"])!, why: text(r["why"])!, use: Span.Use(rawValue: text(r["use"])!)!)
    }
}

private func spansJSON(_ spans: [Span]) -> JSONValue {
    .array(spans.map { s in
        .object(JSONObject([
            ("first", str(s.first.description)), ("last", str(s.last.description)), ("west", .double(s.west)),
            ("south", .double(s.south)), ("east", .double(s.east)), ("north", .double(s.north)),
            ("why", str(s.why)), ("use", str(s.use.rawValue)),
        ]))
    })
}

private func speeds(_ v: JSONValue?) -> ShotSpeeds {
    let o = obj(v)
    var s = ShotSpeeds()
    if let x = number(o["fast_kmh"]) { s.fastKmh = x }
    if let x = number(o["min_leg_km"]) { s.minLegKm = x }
    if let x = number(o["impossible_kmh"]) { s.impossibleKmh = x }
    if let x = number(o["impossible_km"]) { s.impossibleKm = x }
    if let x = number(o["burst_minutes"]) { s.burstMinutes = x }
    return s
}

private func day(_ v: JSONValue?) -> Day? { text(v).map { try! Day.fromisoformat(JSONString($0)) } }

@Test func photosAreGradedAsPythonGradesThem() throws {
    var m = Mismatches("review_shots")
    var seen: [String: Int] = [:]
    for row in try rows("review_shots") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        let got: JSONValue
        switch fn {
        case "grade_shots":
            got = gradedJSON(Shots.grade(photos(input["assets"]), spans: spans(input["spans"]),
                                         until: day(input["until"]), speeds: speeds(input["speeds"])))
        case "grade_by_origin":
            let origins = Set(array(input["origins"]).compactMap { text($0).flatMap(Origin.init(rawValue:)) })
            let (shots, other) = Shots.gradeByOrigin(
                photos(input["assets"]), spans: spans(input["spans"]), origins: origins,
                since: day(input["since"])!, until: day(input["until"]), speeds: speeds(input["speeds"]))
            got = .object(JSONObject([("shots", gradedJSON(shots)), ("other", .int(other))]))
        case "left_out":
            got = .object(JSONObject(Shots.leftOut(graded(input["shots"])).map { ($0.0, .int($0.1)) }))
        case "carry_frozen":
            got = gradedJSON(Shots.carryFrozen(graded(input["shots"])))
        case "nearest_in_time":
            got = .array(Shots.nearestInTime(array(input["times"]).map { moment($0)! }, moment(input["at"])!)
                .map { .int($0) })
        case "too_fast":
            got = .bool(Shots.tooFast(number(input["km"])!, moment(input["a"])!, moment(input["b"])!,
                                      number(input["fast_kmh"])!))
        case "load_spans":
            let path = "/conformance-root/spans.json"
            do {
                got = spansJSON(try Span.load(try payload(row["in"]), path: path))
            } catch {
                m.check(out["error"] != nil && text(out["message"]) == "\(error)",
                        "load_spans: \(error) vs \(Py.r(row["out"]!))")
                continue
            }
        default:
            m.check(false, "a function the Swift suite does not know: \(fn)")
            continue
        }
        guard let want = out["value"] else {
            m.check(false, "\(fn): Python raised \(Py.r(row["out"]!)), Swift gave \(Py.r(got))")
            continue
        }
        // Key order too, where Python's dict has one.
        let ordered = fn == "left_out" ? written(got) == written(want) : true
        m.check(ordered && sameValue(got, want), "\(fn) \(Py.r(row["in"]!).prefix(300)):\n\(Py.r(got).prefix(800))\nvs\n\(Py.r(want).prefix(800))")
    }
    m.report()
    for fn in ["grade_shots", "grade_by_origin", "left_out", "carry_frozen", "nearest_in_time",
               "too_fast", "load_spans"]
    {
        #expect(seen[fn, default: 0] > 0, "no fixture of \(fn)")
    }
}
