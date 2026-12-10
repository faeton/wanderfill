import Foundation
import Testing
@testable import WanderGeo
@testable import WanderModel
@testable import WanderReview

// `series_candidates` fixtures: the series half of `plan/review.py` (harvest, the offers,
// the skipped counts and the recall) replayed through WanderReview.

private func shots(_ v: JSONValue?) -> [Shot] {
    array(v).map { row in
        let r = obj(row)
        return Shot(taken: moment(r["taken"])!, takenUTC: moment(r["taken_utc"]), lat: number(r["lat"])!,
                    lon: number(r["lon"])!, origin: Origin(rawValue: text(r["origin"])!)!,
                    kind: ShotKind(rawValue: text(r["kind"])!)!, use: ShotUse(rawValue: text(r["use"])!)!,
                    late: r["late"] == .bool(true), id: text(r["uuid"])!, zone: int(r["zone"]))
    }
}

private func point(_ v: JSONValue?) -> SeriesPoint {
    let p = obj(v)
    return SeriesPoint(id: int(p["id"])!, seriesID: int(p["series_id"])!, name: text(p["name"])!,
                       lat: number(p["lat"])!, lon: number(p["lon"])!)
}

private func pointJSON(_ p: SeriesPoint) -> JSONValue {
    .object(JSONObject([("id", .int(p.id)), ("series_id", .int(p.seriesID)), ("name", str(p.name)),
                        ("lat", .double(p.lat)), ("lon", .double(p.lon))]))
}

private func objects(_ v: JSONValue?) -> [SeriesObjectKey: SeriesPoint] {
    var out: [SeriesObjectKey: SeriesPoint] = [:]
    for row in array(v) {
        let r = array(row)
        out[SeriesObjectKey(series: int(r[0])!, item: int(r[1])!)] = point(r[2])
    }
    return out
}

private func catalogue(_ v: JSONValue?) -> [Int: SeriesInfo] {
    var out: [Int: SeriesInfo] = [:]
    for row in array(v) {
        let r = array(row)
        var items: [Int: String] = [:]
        for pair in array(r[2]) { items[int(array(pair)[0])!] = text(array(pair)[1])! }
        out[int(r[0])!] = SeriesInfo(name: text(r[1])!, items: items)
    }
    return out
}

private func ticked(_ v: JSONValue?) throws(PyError) -> [Int: Set<Int>] {
    try SeriesCandidates.ids(array(v).map { row in
        let r = array(row)
        return (series: r[0], items: array(r[1]))
    })
}

private func candidateJSON(_ c: SeriesCandidate) -> JSONValue {
    .object(JSONObject([
        ("series", .int(c.series)), ("item", .int(c.item)), ("series_name", str(c.seriesName)),
        ("name", str(c.name)), ("lat", .double(c.lat)), ("lon", .double(c.lon)), ("km", .double(c.km)),
        ("at", str(c.at.description)), ("photos", .int(c.photos)), ("days", .int(c.days)),
        ("origins", .array(c.origins.map(str))), ("fast_near", .int(c.fastNear)),
        ("conflict", .bool(c.conflict)), ("thin", .bool(c.thin)), ("one_spot", .bool(c.oneSpot)),
    ]))
}

/// A reader that answers what Python's reader answered, and says what was asked for.
private actor Recorded: SeriesTileSource {
    let answers: [String: (points: [SeriesPoint], failed: Bool)]
    var asked: [JSONValue] = []
    var unknown = false

    init(_ tiles: JSONValue?) {
        var a: [String: (points: [SeriesPoint], failed: Bool)] = [:]
        for t in array(tiles) {
            let r = array(t)
            a["\(int(r[0])!),\(int(r[1])!)"] = (array(r[2]).map(point), r[3] == .bool(true))
        }
        answers = a
    }

    func seriesPoints(z: Int, x: Int, y: Int) async throws(GeoError) -> [SeriesPoint] {
        asked.append(.array([.int(x), .int(y)]))
        guard let a = answers["\(x),\(y)"] else {
            unknown = true
            return []
        }
        return a.points
    }

    func isFailed(_ key: TileKey) async -> Bool { answers["\(key.x),\(key.y)"]?.failed ?? false }
}

/// The keys of an object, in order.
private func keys(_ v: JSONValue?) -> [String] {
    if case .object(let o) = v { return o.entries.map { Py.text($0.key) } }
    return []
}

@Test func seriesCandidatesAreFoundAsPythonFindsThem() async throws {
    var m = Mismatches("series_candidates")
    var seen: [String: Int] = [:]
    for row in try rows("series_candidates") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        let given = shots(input["shots"])
        let got: JSONValue
        var ordered = true
        do {
            switch fn {
            case "harvest":
                let reader = Recorded(input["tiles"])
                let h = try await SeriesCandidates.harvest(
                    given, reader: reader, radiusKm: number(input["radius_km"])!, zoom: int(input["zoom"])!)
                got = .object(JSONObject([
                    ("objects", .array(h.order.map {
                        .array([.int($0.series), .int($0.item), pointJSON(h.objects[$0]!)])
                    })),
                    ("unread", .int(h.unread)), ("asked", .array(await reader.asked)),
                ]))
                if await reader.unknown { m.check(false, "harvest asked for a tile Python did not") }
            case "find_candidates":
                let radius = number(input["radius_km"])!
                try SeriesCandidates.checkRadius(radius)
                let t = try ticked(input["ticked"])
                got = .array(try SeriesCandidates.findCandidates(
                    given, objects: objects(input["objects"]), catalogue: catalogue(input["catalogue"]),
                    ticked: t, radiusKm: radius, skip: Set(array(input["skip"]).map { int($0)! }))
                    .map(candidateJSON))
            case "count_skipped":
                let radius = number(input["radius_km"])!
                try SeriesCandidates.checkRadius(radius)
                let t = try ticked(input["ticked"])
                let counts = try SeriesCandidates.countSkipped(
                    given, objects: objects(input["objects"]), ticked: t, radiusKm: radius,
                    skip: Set(array(input["skip"]).map { int($0)! }))
                got = .object(JSONObject(counts.map { ("\($0.series)", .int($0.count)) }))
                ordered = keys(got) == keys(out["value"])
            case "recall":
                let raw = array(input["radii"])
                let radii = raw.map { number($0)! }
                // `max(radii)`, then the radius, then the lists: Python's order of refusals.
                if let widest = radii.first {
                    try SeriesCandidates.checkRadius(radii.dropFirst().reduce(widest) { $1 > $0 ? $1 : $0 })
                }
                let t = radii.isEmpty ? [:] : try ticked(input["ticked"])
                let rows = try SeriesCandidates.recall(given, objects: objects(input["objects"]), ticked: t,
                                                       radii: radii, catalogue: catalogue(input["catalogue"]))
                // A radius is a key as Python writes the number it was given.
                func key(_ r: Double) -> String { Py.r(raw.first { number($0)! == r }!) }
                got = .object(JSONObject(rows.map { row in
                    var fields: [(String, JSONValue)] = [
                        ("ticked", .int(row.recall.ticked)), ("located", .int(row.recall.located)),
                        ("found", .object(JSONObject(row.recall.found.map { (key($0.radius), .int($0.count)) }))),
                        ("no_photo", .array(row.recall.noPhoto.map { .int($0) })),
                    ]
                    if let names = row.recall.noPhotoNames {
                        fields.append(("no_photo_names", .object(JSONObject(names.map { ("\($0.item)", str($0.name)) }))))
                    }
                    return ("\(row.series)", .object(JSONObject(fields)))
                }))
                let want = obj(out["value"])
                ordered = keys(got) == keys(out["value"])
                    && obj(got).entries.allSatisfy { e in keys(obj(e.value)["found"]) == keys(want[e.key].flatMap { obj($0)["found"] }) }
            default:
                m.check(false, "a function the Swift suite does not know: \(fn)")
                continue
            }
        } catch let error as PyError {
            let message = text(out["message"]) ?? ""
            let same = out["error"] != nil && text(out["error"]) == error.type
                && (out["accidental"] == .bool(true) || message == error.message)
            m.check(same, "\(fn): Swift raised \(error), Python \(Py.r(row["out"]!))")
            continue
        } catch {
            m.check(false, "\(fn): Swift raised \(error), Python \(Py.r(row["out"]!))")
            continue
        }
        guard let want = out["value"] else {
            m.check(false, "\(fn): Python raised \(Py.r(row["out"]!)), Swift gave \(Py.r(got).prefix(300))")
            continue
        }
        m.check(ordered && sameValue(got, want),
                "\(fn) \(Py.r(row["in"]!).prefix(300)):\n\(Py.r(got).prefix(800))\nvs\n\(Py.r(want).prefix(800))")
    }
    m.report()
    for fn in ["harvest", "find_candidates", "count_skipped", "recall"] {
        #expect(seen[fn, default: 0] > 0, "no fixture of \(fn)")
    }
}
