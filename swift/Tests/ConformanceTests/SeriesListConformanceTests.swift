import Foundation
import Testing
@testable import WanderModel
@testable import WanderReview

// `series_list` fixtures: the list and the plan of `plan/review.py` (making a list, loading
// one, its page, the answers to it, and the plans made from them) replayed through
// WanderReview.

private let listPath = "/conformance-root/review.json"
private let answersPath = "/conformance-root/series-answers.json"
private let when = "2026-01-01T00:00:00+00:00"

/// What the client answered when Python asked, and nothing it was not asked.
private struct Recorded: SeriesPlanReads {
    let input: JSONObject

    struct NotAsked: Error {}

    func accountID() async throws -> Int {
        guard let n = int(input["account"]) else { throw NotAsked() }
        return n
    }

    func series(_ id: Int) async throws -> (info: SeriesInfo, ticked: Set<Int>) {
        guard case .object(let s)? = input["series"] else { throw NotAsked() }
        var items: [Int: String] = [:]
        for pair in array(s["items"]) { items[int(array(pair)[0])!] = text(array(pair)[1])! }
        return (SeriesInfo(name: text(s["name"])!, items: items), Set(array(s["ticked"]).map { int($0)! }))
    }

    func snapshot() async throws -> JSONValue {
        guard let s = input["snapshot"], s != .null else { throw NotAsked() }
        return s
    }
}

private func bytesOf(_ s: String?) -> [UInt8] { Array((s ?? "").utf8) }

private func pairs(_ v: JSONValue?) -> [SeriesObjectKey: JSONValue] {
    var out: [SeriesObjectKey: JSONValue] = [:]
    for row in array(v) {
        let r = array(row)
        out[SeriesObjectKey(series: int(r[0])!, item: int(r[1])!)] = r[2]
    }
    return out
}

@Test func seriesListsAreWhatPythonMakesOfThem() async throws {
    var m = Mismatches("series_list")
    var seen: [String: Int] = [:]
    for row in try rows("series_list") {
        let input = obj(row["in"]), out = obj(row["out"])
        let fn = text(input["fn"]) ?? ""
        seen[fn, default: 0] += 1
        // Each case gives Swift's outcome in the fixture's terms: the value, or the error.
        var got: JSONValue = .null
        var error: (type: String, message: String)?
        do {
            switch fn {
            case "make":
                let a = obj(input["args"])
                got = .string(JSONString(String(decoding: try SeriesList.make(
                    account: a["account"]!, created: a["created"]!, params: a["params"]!,
                    coverage: a["coverage"]!, leftOut: a["left_out"]!, candidates: a["candidates"]!,
                    format: a["format"]!).json(), as: UTF8.self)))
            case "load":
                let list = try SeriesList.load(try payload(.object(input)), path: listPath)
                got = .string(JSONString(String(decoding: list.json(), as: UTF8.self)))
            case "page":
                let list = try SeriesList.load(try payload(input["manifest"]), path: listPath)
                let page = Array(try list.renderPage().utf8)
                got = .object(JSONObject([("sha256", .string(JSONString(Digest.sha256Hex(page)))),
                                          ("size", .int(page.count))]))
            case "answers":
                let list = try SeriesList.load(try payload(input["manifest"]), path: listPath)
                let a = try list.readAnswers(try payload(.object(input)), path: answersPath)
                got = .object(JSONObject([
                    ("answers", .array(a.answers.map {
                        .array([.int($0.key.series), .int($0.key.item), str($0.answer)])
                    })),
                    ("sha256", str(a.sha256)),
                    ("said", .array(a.said.map {
                        .array([.int($0.key.series), .int($0.key.item), .array($0.texts.map(str))])
                    })),
                ]))
            case "plan_series":
                let list = try SeriesList.load(try payload(input["manifest"]), path: listPath)
                var answers: [SeriesObjectKey: String] = [:]
                for (k, v) in pairs(input["answers"]) { answers[k] = text(v) ?? "\(Py.r(v)) is no answer" }
                let said = input["said"] == .null ? nil : pairs(input["said"]).mapValues {
                    array($0).map { text($0)! }
                }
                let plan = try await SeriesPlans.forSeries(
                    list, answers: answers, seriesID: int(input["series_id"])!, reads: Recorded(input: input),
                    answersSHA256: text(input["answers_sha256"]), said: said, created: when)
                got = .string(JSONString(String(decoding: try plan.encoded(), as: UTF8.self)))
            case "plan_named":
                guard case .string(let name) = input["name"], case .string(let said) = input["said"] else {
                    throw FixtureError.shape("plan_named")
                }
                let plan = try await SeriesPlans.forNamed(
                    seriesID: int(input["series_id"])!, name: name, said: said,
                    reads: Recorded(input: input), created: when)
                got = .string(JSONString(String(decoding: try plan.encoded(), as: UTF8.self)))
            default:
                m.check(false, "a function the Swift suite does not know: \(fn)")
                continue
            }
        } catch let e as PlanLoadError {
            error = ("PlanInvalid", e.description)
        } catch let e as SeriesPlanError {
            error = (e.type, e.message)
        } catch let e as PyError {
            error = (e.type, e.message)
        } catch {
            m.check(false, "\(fn): Swift raised \(error), Python \(Py.r(row["out"]!))")
            continue
        }
        if let error {
            let same = text(out["error"]) == error.type
                && (out["accidental"] == .bool(true) || text(out["message"]) == error.message)
            m.check(same, "\(fn) \(Py.r(row["in"]!).prefix(300)):\n Swift raised \(error.type): "
                    + "\(error.message)\n Python \(Py.r(row["out"]!).prefix(600))")
            continue
        }
        guard let want = out["value"] else {
            m.check(false, "\(fn) \(Py.r(row["in"]!).prefix(300)): Python raised "
                    + "\(Py.r(row["out"]!)), Swift gave \(Py.r(got).prefix(300))")
            continue
        }
        // Texts are compared as the bytes they are, the rest as Python compares values.
        let same: Bool
        if case .string(let w) = want, case .string(let g) = got {
            same = bytesOf(Py.text(w)) == bytesOf(Py.text(g))
        } else {
            same = sameValue(got, want)
        }
        m.check(same, "\(fn) \(Py.r(row["in"]!).prefix(300)):\n Swift  \(Py.str(got).prefix(1500))\n "
                + "Python \(Py.str(want).prefix(1500))")
    }
    m.report()
    for fn in ["make", "load", "page", "answers", "plan_series", "plan_named"] {
        #expect(seen[fn, default: 0] > 0, "no fixture of \(fn)")
    }
}

/// The page templates in Swift are the package's own files, byte for byte.
@Test func pageTemplatesAreThePackagesPages() throws {
    let plan = conformanceDir.deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("src/wanderfill/plan")
    for (file, template) in [("review_page.html", PageTemplate.review),
                             ("trips_page.html", PageTemplate.trips)] {
        let data = try Data(contentsOf: plan.appendingPathComponent(file))
        #expect([UInt8](data) == Array(template.utf8),
                "\(file) differs from PageTemplate: run Tools/embed-pages.py")
    }
}
