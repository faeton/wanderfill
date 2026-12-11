import Foundation
import Testing
@testable import WanderModel

/// Phase 1's conformance suite (docs/swift-rebuild.md, section 7.2): every fixture the
/// Python suite recorded with `tests/conformance.py` is run through the Swift port, and must
/// come out as Python's output, byte for byte where section 6.1 says so.
///
/// Record them again with:
///     .venv/bin/pytest -q --record-conformance=swift/Fixtures/conformance

let conformanceDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures/conformance")

/// The rows of one fixture file, each parsed with the (already verified) JSON reader.
func rows(_ name: String) throws -> [JSONObject] {
    let text = try String(contentsOf: conformanceDir.appendingPathComponent("\(name).jsonl"),
                          encoding: .ascii)
    return try text.split(separator: "\n").map { line in
        guard case .object(let o) = try JSONParser.parse(String(line)) else {
            throw FixtureError.shape(name)
        }
        return o
    }
}

enum FixtureError: Error { case shape(String) }

/// Every kind of fixture that a test of this target replays (section 7.2). The inventory
/// test fails when the recorder writes a kind that is not here: that is "pending".
let replayedKinds: Set<String> = [
    // phase 1: WanderModel
    "answers_file", "basis", "fingerprint", "journal_name", "json_of", "list_file", "op_key",
    "plan_file", "plan_load", "regions_touched", "validate",
    // phase 2: reads
    "read_request", "transport_read", "visit_row", "strict_list", "read_fn",
    // phase 2: tiles and the resolver
    "tile_math", "tile_parse", "tile_fetch", "tile_reader", "tile_shapes", "series_points",
    "resolver", "geocoder_reply", "coord_map",
    // phase 2: whoami, export, state
    "cli",
    // phase 3: sources, grading and reviews
    "review_fn", "track_file", "evidence", "review_shots", "trips", "series_candidates", "trip_list",
    "series_list", "ask", "page_dom",
    // phase 3 on the Mac: the Photos database, replayed where there is a SQLite3 module
    // (PhotosLibraryConformanceTests)
    "photos_library",
]

/// Recorded, and not replayed yet: `Fixtures/conformance/pending.json`, each kind with
/// what it waits for. The parity report reads the same file. The list only gets shorter,
/// and phase 2 ends with it empty.
let pendingKinds: Set<String> = {
    guard let data = try? Data(contentsOf: conformanceDir.appendingPathComponent("pending.json")),
          case .object(let o)? = try? JSONParser.parse([UInt8](data)),
          case .object(let pending)? = o["pending"] else { return [] }
    return Set(pending.entries.map { Py.text($0.key) })
}()

/// Bytes from a fixture: `{"bytes": base64}` or `{"gzip": base64}`.
func payload(_ v: JSONValue?) throws -> [UInt8] {
    guard case .object(let o) = v else { throw FixtureError.shape("payload") }
    if case .string(let s) = o["gzip"] {
        return try Gzip.decompress([UInt8](Data(base64Encoded: Py.text(s))!))
    }
    guard case .string(let s) = o["bytes"] else { throw FixtureError.shape("payload") }
    return [UInt8](Data(base64Encoded: Py.text(s))!)
}

func text(_ v: JSONValue?) -> String? {
    if case .string(let s) = v { return Py.text(s) }
    return nil
}

func obj(_ v: JSONValue?) -> JSONObject {
    if case .object(let o) = v { return o }
    return JSONObject()
}

func planBytes(_ v: JSONValue) -> [UInt8] { (try? JSONWriter.encode(v, .plan)) ?? [] }

/// Collect the differences of one fixture kind and report how many, with the first few.
struct Mismatches {
    let kind: String
    var total = 0
    var bad: [String] = []

    init(_ kind: String) { self.kind = kind }

    mutating func check(_ ok: Bool, _ what: @autoclosure () -> String) {
        total += 1
        if !ok { bad.append(what()) }
    }

    func report(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(total > 0, "\(kind): no fixtures", sourceLocation: sourceLocation)
        let summary = "\(kind): \(bad.count) of \(total) differ:\n"
            + bad.prefix(8).joined(separator: "\n---\n")
        #expect(bad.isEmpty, Comment(rawValue: summary), sourceLocation: sourceLocation)
    }
}

@Test func opKeys() throws {
    var m = Mismatches("op_key")
    for row in try rows("op_key") {
        let out = obj(row["out"])
        let op = try WireOp(obj(row["in"]))
        let key: String
        do { key = try OpKeys.key(op) } catch { key = "error " + error.description }
        let want = text(out["key"]) ?? "error " + (text(out["key_error"]) ?? "?")
        let legacy: String?
        do { legacy = try OpKeys.legacyKey(op) } catch { legacy = "error " + error.description }
        let wantLegacy = text(out["legacy_key"])
            ?? text(out["legacy_key_error"]).map { "error " + $0 }
        m.check(key == want && legacy == wantLegacy,
                "\(Py.r(op.json)): swift \(key) \(legacy ?? "nil"), python \(want) \(wantLegacy ?? "nil")")
    }
    m.report()
}

@Test func basisAndFingerprint() throws {
    var m = Mismatches("basis")
    for row in try rows("basis") {
        let input = obj(row["in"])
        guard case .array(let regions) = input["regions"] else { throw FixtureError.shape("basis") }
        let got: [UInt8]
        do {
            got = planBytes(try Basis.of(snapshot: input["snapshot"]!, regions: regions))
        } catch {
            got = Array(error.description.utf8)
        }
        let want = planBytes(row["out"]!)
        m.check(got == want, "swift \(String(decoding: got, as: UTF8.self))\npython "
                + String(decoding: want, as: UTF8.self))
    }
    m.report()

    var f = Mismatches("fingerprint")
    for row in try rows("fingerprint") {
        let got = Basis.fingerprint(row["in"]!)
        f.check(got == text(row["out"]), "\(Py.r(row["in"]!)): \(got) vs \(text(row["out"]) ?? "")")
    }
    f.report()
}

@Test func validateMessages() throws {
    var m = Mismatches("validate")
    for row in try rows("validate") {
        let plan = try WirePlan(fields: obj(row["in"]))
        let got = Validate.problems(plan)
        guard case .array(let wantValues) = row["out"] else { throw FixtureError.shape("validate") }
        let want = wantValues.compactMap(text)
        m.check(got == want, "plan \(Py.r(row["in"]!))\n swift  \(got)\n python \(want)")
    }
    m.report()
}

@Test func planFilesRoundTrip() throws {
    var m = Mismatches("plan_file")
    for row in try rows("plan_file") {
        let bytes = try payload(.object(row))
        do {
            let plan = try WirePlan.load(bytes, path: "plan.json")
            let back = try plan.encoded()
            m.check(back == bytes, "written again:\n" + String(decoding: back, as: UTF8.self))
        } catch {
            m.check(false, "\(error)")
        }
    }
    m.report()
}

@Test func planLoad() throws {
    var m = Mismatches("plan_load")
    let path = "/conformance-root/plan.json"
    for row in try rows("plan_load") {
        let bytes = try payload(row["in"])
        let out = obj(row["out"])
        let shown = String(decoding: bytes.prefix(120), as: UTF8.self)
        do {
            var plan = try WirePlan.load(bytes, path: path)
            if out["created_is_now"] != nil {
                let stamped = text(plan.created) ?? ""
                m.check(stamped.hasSuffix("+00:00") && stamped.count >= 25, "created \(stamped)")
                plan.created = .string(JSONString("2026-01-01T00:00:00+00:00"))
            }
            let want = out["plan"].map(planBytes)
            let got = planBytes(plan.json)
            m.check(want == got, "\(shown)\n swift  \(String(decoding: got, as: UTF8.self))\n python "
                    + (text(out["message"]) ?? String(decoding: want ?? [], as: UTF8.self)))
        } catch {
            let got: String
            switch error {
            case .invalid(let msg): got = "PlanInvalid: " + msg
            case .uncaught(let e): got = e.description
            }
            let want = "\(text(out["error"]) ?? "no error"): \(text(out["message"]) ?? "")"
            m.check(got == want, "\(shown)\n swift  \(got)\n python \(want)")
        }
    }
    m.report()
}

@Test func strictReader() throws {
    var m = Mismatches("json_of")
    let path = "/conformance-root/file.json"
    for row in try rows("json_of") {
        let input = obj(row["in"])
        let bytes = try payload(row["in"])
        let what = text(input["what"]) ?? ""
        let out = obj(row["out"])
        let got: String, want: String
        do {
            let v = try Manifest.jsonOf(bytes, path: path, what: what)
            got = "value " + Digest.sha256Hex(try JSONWriter.encode(v, .requestBody))
        } catch let error as PlanLoadError {
            got = "error " + error.description
        } catch {
            got = "error \(error)"
        }
        if let digest = text(out["value_sha256"]) {
            want = "value " + digest
        } else {
            want = "error " + (text(out["message"]) ?? "")
        }
        m.check(got == want, "\(what) \(String(decoding: bytes.prefix(100), as: UTF8.self))\n swift  \(got)\n python \(want)")
    }
    m.report()
}

@Test func listFiles() throws {
    var m = Mismatches("list_file")
    for row in try rows("list_file") {
        let bytes = try payload(.object(row))
        do {
            guard case .object(let stored) = try Manifest.jsonOf(bytes, path: "list.json",
                                                                 what: "trip list") else {
                m.check(false, "not an object")
                continue
            }
            let back = try JSONWriter.encode(.object(stored), .list)
            m.check(back == bytes, "written again differs")
            let digest = try Manifest.storedDigest(stored)
            m.check(digest == text(stored["sha256"]), "digest \(digest) vs \(text(stored["sha256"]) ?? "")")
        } catch {
            m.check(false, "\(error)")
        }
    }
    m.report()
}

@Test func answersFiles() throws {
    var m = Mismatches("answers_file")
    for row in try rows("answers_file") {
        let bytes = try payload(.object(row))
        do {
            let v = try Manifest.jsonOf(bytes, path: "answers.json", what: "answers file")
            let back = try JSONWriter.encode(v, .answers)
            m.check(back == bytes, "written again:\n" + String(decoding: back, as: UTF8.self))
        } catch {
            m.check(false, "\(error)")
        }
    }
    m.report()
}

@Test func journalNames() throws {
    var m = Mismatches("journal_name")
    for row in try rows("journal_name") {
        let input = obj(row["in"])
        var fields = JSONObject()
        fields["account"] = input["account"]
        fields["basis"] = input["basis"]
        let plan = try WirePlan(fields: fields)
        m.check(plan.journalName == text(row["out"]), "\(plan.journalName) vs \(text(row["out"]) ?? "")")
    }
    m.report()
}

@Test func regionsTouched() throws {
    var m = Mismatches("regions_touched")
    for row in try rows("regions_touched") {
        guard case .array(let items) = row["in"] else { throw FixtureError.shape("regions") }
        let ops = try items.map { try WireOp(obj($0)) }
        let got: JSONValue
        do { got = .array(try WirePlan.regionsTouched(ops)) } catch { got = .string(JSONString(error.description)) }
        m.check(Py.eq(got, row["out"]!), "\(Py.r(row["in"]!)): \(Py.repr(got)) vs \(Py.repr(row["out"]!))")
    }
    m.report()
}

/// The executable model is made from exactly the plans `validate` passes, and holds what
/// they say: its regions are Python's `regions_touched` of the apply bucket.
@Test func executableExactlyWhenValid() throws {
    var m = Mismatches("executable")
    var made = 0
    for row in try rows("validate") {
        let plan = try WirePlan(fields: obj(row["in"]))
        guard case .array(let problems) = row["out"] else { throw FixtureError.shape("validate") }
        switch ExecutablePlan.make(plan) {
        case .success(let ex):
            made += 1
            m.check(problems.isEmpty, "made from a plan Python refuses: \(Py.r(row["in"]!))")
            let applied = plan.ops.filter { Py.eq($0.bucket, .string(JSONString("apply"))) }
            let python = try WirePlan.regionsTouched(applied)
            m.check(Py.eq(.array(python), .array(ex.regionsTouched.map(\.json))),
                    "regions \(ex.regionsTouched) vs \(Py.repr(.array(python)))")
            for e in ex.entries { m.check(e.key == (try? OpKeys.key(e.wire)), "key") }
        case .failure(let p):
            m.check(!problems.isEmpty || p.messages.allSatisfy { $0.contains("past what") },
                    "refused a plan Python accepts: \(p.messages)")
        }
    }
    #expect(made > 100)
    m.report()
}

/// Answers files the two HTML pages wrote, `JSON.stringify(..., null, 1) + "\n"`, are among
/// the inputs Swift reads (section 6.1). If a change in the tests stops feeding them, the
/// exit criterion "reads every answers file the pages write" would pass on nothing.
@Test func pageAnswersAreAmongTheInputs() throws {
    var page = 0
    for row in try rows("json_of") where text(obj(row["in"])["what"]) == "answers file" {
        let bytes = try payload(row["in"])
        if bytes.suffix(2) == [0x7D, 0x0A] { page += 1 }
    }
    #expect(page >= 10, "\(page) answers files in the pages' form")
}

@Test func inventoryMatchesTheFiles() throws {
    let data = try Data(contentsOf: conformanceDir.appendingPathComponent("inventory.json"))
    guard case .object(let inv) = try JSONParser.parse([UInt8](data)),
          case .object(let counts) = inv["fixtures"] else { throw FixtureError.shape("inventory") }
    for e in counts.entries {
        let n = try rows(Py.text(e.key)).count
        #expect(.int(n) == e.value, "\(Py.text(e.key)): \(n) rows")
    }
    // A kind the recorder writes and no test here replays is pending. There is none.
    let recorded = Set(counts.entries.map { Py.text($0.key) })
    let unknown = recorded.subtracting(replayedKinds).subtracting(pendingKinds)
    #expect(unknown.isEmpty, "recorded, and neither replayed nor listed as pending: \(unknown.sorted())")
    #expect(replayedKinds.isDisjoint(with: pendingKinds))
    #expect(replayedKinds.subtracting(recorded).isEmpty,
            "replayed and not recorded: \(replayedKinds.subtracting(recorded).sorted())")
}
