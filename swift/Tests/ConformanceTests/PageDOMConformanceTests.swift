import Foundation
import Testing
@testable import WanderModel
@testable import WanderReview

// `page_dom` fixtures: each run of `tests/trips_page_dom.js` or `tests/review_page_dom.js`
// by the Python suite, run again by node on the page Swift renders from the same list, with
// the same body. What node prints and its exit status must be what Python's page gave.
//
// node comes from PATH. Without it the test fails; set WANDERFILL_SKIP_NODE=1 to skip it on
// a machine with no node, which CI never does.

private let repoRoot = conformanceDir.deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()

private let node: String? = {
    let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
    for dir in path.split(separator: ":") {
        let p = "\(dir)/node"
        if FileManager.default.isExecutableFile(atPath: p) { return p }
    }
    return nil
}()

private let skipNode = node == nil
    && ProcessInfo.processInfo.environment["WANDERFILL_SKIP_NODE"] == "1"
    && ProcessInfo.processInfo.environment["CI"] == nil

/// node's stdout, stderr and exit status on `harness PAGE BODY`.
private func runNode(_ node: String, harness: URL, page: URL, body: URL, dir: URL) throws
    -> (stdout: String, stderr: String, status: Int32)
{
    let errFile = dir.appendingPathComponent("stderr.txt")
    FileManager.default.createFile(atPath: errFile.path, contents: nil)
    let err = try FileHandle(forWritingTo: errFile)
    defer { try? err.close() }
    let out = Pipe()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: node)
    p.arguments = [harness.path, page.path, body.path]
    p.standardOutput = out
    p.standardError = err
    p.standardInput = FileHandle.nullDevice
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let stderr = String(decoding: (try? Data(contentsOf: errFile)) ?? Data(), as: UTF8.self)
    return (String(decoding: data, as: UTF8.self), stderr, p.terminationStatus)
}

@Test(.disabled(if: skipNode, "no node on PATH, and WANDERFILL_SKIP_NODE=1"))
func pageScriptsRunOnSwiftsPagesAsOnPythons() throws {
    let node = try #require(node, "no node on PATH: install it, or set WANDERFILL_SKIP_NODE=1 off CI")
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("wf-page-dom-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let page = dir.appendingPathComponent("page.html"), body = dir.appendingPathComponent("body.js")

    var m = Mismatches("page_dom")
    var seen: [String: Int] = [:]
    for row in try rows("page_dom") {
        let input = obj(row["in"]), out = obj(row["out"])
        let kind = text(input["fn"]) ?? ""
        seen[kind, default: 0] += 1
        let list = try payload(input["list"])
        let html: String
        switch kind {
        case "trips":
            html = try TripList.load(list, path: "/conformance-root/list.json").renderPage()
        case "review":
            html = try SeriesList.load(list, path: "/conformance-root/review.json").renderPage()
        default:
            m.check(false, "a page the Swift suite does not know: \(kind)")
            continue
        }
        guard case .string(let code)? = input["body"] else { throw FixtureError.shape("page_dom") }
        try Data(html.utf8).write(to: page)
        try Data(Py.text(code).utf8).write(to: body)
        let harness = repoRoot.appendingPathComponent("tests/\(kind == "trips" ? "trips" : "review")_page_dom.js")
        let got = try runNode(node, harness: harness, page: page, body: body, dir: dir)
        let want = text(out["stdout"]) ?? "", status = int(out["status"]) ?? -1
        m.check(got.stdout == want && Int(got.status) == status,
                "\(kind) \(Py.text(code).prefix(300)):\n Swift's page  \(got.status) "
                + "\(got.stdout.prefix(1500)) \(got.stderr.prefix(600))\n Python's page \(status) \(want.prefix(1500))")
    }
    m.report()
    for kind in ["trips", "review"] {
        #expect(seen[kind, default: 0] > 0, "no fixture of the \(kind) page")
    }
}
