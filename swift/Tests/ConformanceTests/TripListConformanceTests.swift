import Foundation
import Testing
@testable import WanderModel
@testable import WanderReview

// `trip_list` fixtures: `plan/trip_list.py` replayed through WanderReview.

private let listPath = "/conformance-root/list.json"
private let answersPath = "/conformance-root/answers.json"

private func listOf(_ v: JSONValue?) throws -> TripList {
    try TripList.load(try payload(v), path: listPath)
}

private func failure(_ m: inout Mismatches, _ label: String, _ e: TripsError, _ out: JSONObject) {
    m.check(text(out["error"]) == e.type && text(out["message"]) == e.message,
            "\(label): Swift refused \(e.type): \(e.message)\nPython: \(Py.r(.object(out)))")
}

@Test func tripListsAreReadBuiltAndAnsweredAsPythonDoes() throws {
    var m = Mismatches("trip_list")
    var seen: [String: Int] = [:]
    for row in try rows("trip_list") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        let label = fn
        do {
            let got: JSONValue
            var exact = false
            switch fn {
            case "load":
                got = .object(try listOf(input["list"]).stored())
                exact = true
            case "build_list":
                let visits: [(key: JSONValue, rows: [JSONValue])] = array(input["visits"]).map { pair in
                    let p = array(pair)
                    return (p[0], array(p[1]).map { r in
                        let o = obj(r)
                        if case .object(var v)? = o["visit"] {
                            // A `Visit` as `_live_visit` reads it: its fields, the region among them.
                            v["region"] = v["region"] ?? .null
                            return .object(v)
                        }
                        return o["row"]!
                    })
                }
                var names: [Int: JSONString] = [:]
                for pair in array(input["names"]) {
                    let p = array(pair)
                    if case .string(let s) = p[1] { names[int(p[0])!] = s }
                }
                let list = try TripList.build(
                    array(input["runs"]).map(run), bounds(input["boundaries"]), account: int(input["account"])!,
                    created: text(input["created"])!, names: names, visits: visits, trips: array(input["trips"]),
                    params: input["params"]!, sources: array(input["sources"]), noTrack: input["no_track"] == .bool(true),
                    coverage: input["coverage"]!, leftOut: input["left_out"]!,
                    sweep: array(input["sweep"]).map { let r = array($0)
                        return SweepRow(gapDays: int(r[0])!, runs: int(r[1])!, suggested: int(r[2])!, held: int(r[3])!) },
                    assets: assets(input["assets"]) ?? [:])
                got = .object(try list.stored())
                exact = true
            case "render_page":
                got = .object(JSONObject([("data", str(try listOf(input["list"]).pageDataText()))]))
            case "read_answers":
                let list = try listOf(input["list"])
                let (answers, sha) = try list.readAnswers(try payload(input["answers"]), path: answersPath)
                got = .object(JSONObject([("answers", .object(answers)), ("sha256", str(sha))]))
                exact = true
            case "words_problem":
                guard case .string(let s)? = input["text"] else { continue }
                got = TripList.wordsProblem(s).map(str) ?? .null
            case "said_problem":
                got = TripList.saidProblem(input["text"]!).map(str) ?? .null
            case "left_out":
                got = .object(TripList.leftOut(obs(input["obs"]), since: text(input["since"]).map { try! Day.fromisoformat(JSONString($0)) },
                                               until: text(input["until"]).map { try! Day.fromisoformat(JSONString($0)) },
                                               otherOrigin: int(input["other_origin"])!, noPlace: int(input["no_place"])!))
                exact = true
            default:
                m.check(false, "a function the Swift suite does not know: \(fn)")
                continue
            }
            guard let want = out["value"] else {
                m.check(false, "\(label): Python refused \(Py.r(.object(out))), Swift gave \(Py.r(got).prefix(300))")
                continue
            }
            let same = exact ? written(got) == written(want) : sameValue(got, want)
            if !same {
                let (a, b) = (Array(written(got).unicodeScalars), Array(written(want).unicodeScalars))
                let at = (90..<max(90, min(a.count, b.count))).first { a[$0] != b[$0] } ?? min(a.count, b.count)
                func around(_ x: [Unicode.Scalar]) -> String {
                    String(String.UnicodeScalarView(x[max(0, at - 300)..<min(x.count, at + 200)]))
                }
                m.check(false, "\(label) at \(at):\n\(around(a))\nvs\n\(around(b))")
            } else {
                m.check(true, "")
            }
        } catch let e as TripsError {
            if out["value"] != nil {
                m.check(false, "\(label): Swift refused \(e.type): \(e.message), Python answered")
            } else {
                failure(&m, label, e, out)
            }
        }
    }
    m.report()
    for fn in ["load", "build_list", "render_page", "read_answers", "words_problem", "said_problem", "left_out"] {
        #expect(seen[fn, default: 0] > 0, "no fixture of \(fn)")
    }
}
