import Foundation
import Testing
@testable import WanderModel
@testable import WanderReview

// `ask` fixtures: `plan/trip_ask.py` and `plan/series_ask.py` replayed through WanderReview,
// each record into an answers file of its own in a temporary directory.

@Test func questionsAndRecordsAreWhatPythonMakes() throws {
    var m = Mismatches("ask")
    var seen: [String: Int] = [:]
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ask-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    let answersPath = root + "/answers.json"
    for row in try rows("ask") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        try? FileManager.default.removeItem(atPath: answersPath)
        if case .object = input["before"] ?? .null {
            FileManager.default.createFile(atPath: answersPath, contents: Data(try payload(input["before"])))
        }
        var got: JSONValue = .null
        var refused: TripsError?
        do {
            switch fn {
            case "trip_questions":
                let list = try TripList.load(try payload(input["list"]), path: "/conformance-root/list.json")
                got = try TripAsk.questions(list, answers: input["answers"].flatMap { if case .object(let o) = $0 { o } else { nil } })
            case "series_questions":
                let list = try SeriesList.load(try payload(input["list"]), path: "/conformance-root/list.json")
                var answers: [SeriesObjectKey: String]?
                if case .array(let rows)? = input["answers"] {
                    answers = [:]
                    for r in rows { let a = array(r); answers![SeriesObjectKey(series: int(a[0])!, item: int(a[1])!)] = text(a[2])! }
                }
                got = SeriesAsk.questions(list, answers: answers, series: int(input["series"]))
            case "trip_record":
                let list = try TripList.load(try payload(input["list"]), path: "/conformance-root/list.json")
                let runs = array(input["runs"]).map { p in (text(array(p)[0])!, obj(array(p)[1])) }
                let cuts = array(input["cuts"]).map { p in (text(array(p)[0])!, array(p)[1]) }
                let answers = try TripAsk.record(path: answersPath, list: list, said: input["said"]!, runs: runs, cuts: cuts,
                                                 replace: input["replace"] == .bool(true))
                got = .object(JSONObject([("answers", .object(answers)),
                                          ("file", str(try String(contentsOfFile: answersPath, encoding: .utf8)))]))
            case "series_record":
                let list = try SeriesList.load(try payload(input["list"]), path: "/conformance-root/list.json")
                let items = array(input["items"]).map { p in (text(array(p)[0])!, array(p)[1]) }
                let answers = try SeriesAsk.record(path: answersPath, list: list, said: input["said"]!, items: items,
                                                   replace: input["replace"] == .bool(true))
                let rows: [JSONValue] = answers.byItem.sorted { $0.key < $1.key }.map {
                    .array([.int($0.key.series), .int($0.key.item), str($0.value)])
                }
                got = .object(JSONObject([("answers", .array(rows)),
                                          ("file", str(try String(contentsOfFile: answersPath, encoding: .utf8)))]))
            case "pairs":
                got = .array(try TripAsk.pairs(array(input["specs"]).map { text($0)! }, what: text(input["what"])!)
                    .map { .array([str($0.0), str($0.1)]) })
            case "days_of":
                got = .array(try TripAsk.daysOf(array(input["specs"]).map { text($0)! })
                    .map { .array([str($0.0), .array($0.1.map(str))]) })
            default:
                m.check(false, "a function the Swift suite does not know: \(fn)")
                continue
            }
        } catch let e as TripsError {
            refused = e
        }
        if let e = refused {
            let message = e.message.replacingOccurrences(of: root, with: "/conformance-root")
            m.check(text(out["error"]) == e.type && text(out["message"]) == message,
                    "\(fn): Swift refused \(e.type): \(message)\nPython: \(Py.r(.object(out)))")
            continue
        }
        guard let want = out["value"] else {
            m.check(false, "\(fn): Python refused \(Py.r(.object(out))), Swift gave \(Py.r(got).prefix(300))")
            continue
        }
        var mine = got
        if case .object(var o) = got, case .string(let f)? = o["file"] {
            o["file"] = str(Py.text(f))
            mine = .object(o)
        }
        m.check(written(mine) == written(want), "\(fn):\n\(written(mine).prefix(2500))\nvs\n\(written(want).prefix(2500))")
    }
    m.report()
    for fn in ["trip_questions", "series_questions", "trip_record", "series_record", "pairs", "days_of"] {
        #expect(seen[fn, default: 0] > 0, "no fixture of \(fn)")
    }
}
