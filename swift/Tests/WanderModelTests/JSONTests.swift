import Foundation
import Testing
@testable import WanderModel

/// The JSON spike of phase 0 (docs/swift-rebuild.md, section 6.2): every case Python
/// recorded with `Tools/record-json-fixtures.py` is read and written again here, and must
/// come out byte for byte, or fail with Python's message.

let fixtureDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures/json")

struct RecordedCase: Sendable, CustomStringConvertible {
    let index: Int
    let input: [UInt8]
    let error: String?
    let outputs: [String: (bytes: [UInt8]?, error: String?)]

    var description: String {
        "case \(index): \(String(decoding: input.prefix(40), as: UTF8.self))"
    }
}

func loadCases() throws -> [RecordedCase] {
    let data = try Data(contentsOf: fixtureDir.appendingPathComponent("cases.json"))
    let doc = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    return (doc["cases"] as! [[String: Any]]).enumerated().map { i, c in
        let input = [UInt8](Data(base64Encoded: c["input"] as! String)!)
        let err = (c["error"] as? [String: Any])?["message"] as? String
        var outs: [String: (bytes: [UInt8]?, error: String?)] = [:]
        for (name, v) in (c["outputs"] as? [String: [String: Any]]) ?? [:] {
            if let b = v["bytes"] as? String {
                outs[name] = ([UInt8](Data(base64Encoded: b)!), nil)
            } else {
                outs[name] = (nil, v["message"] as? String)
            }
        }
        return RecordedCase(index: i, input: input, error: err, outputs: outs)
    }
}

let dialects: [String: JSONDialect] = [
    "plan": .plan, "list": .list, "canonical": .canonical, "hashMaterial": .hashMaterial,
    "journal": .journal, "report": .report, "answers": .answers, "stats": .stats,
    "requestBody": .requestBody,
]

@Test func everyRecordedCase() throws {
    let cases = try loadCases()
    #expect(cases.count > 100)
    var checked = 0
    for c in cases {
        let parsed: JSONValue
        do {
            parsed = try JSONParser.parse(c.input)
        } catch {
            #expect(c.error == error.description, "\(c)")
            continue
        }
        #expect(c.error == nil, "\(c): Swift read it, Python refused: \(c.error ?? "")")
        #expect(Set(c.outputs.keys) == Set(dialects.keys))
        for (name, expected) in c.outputs {
            let dialect = dialects[name]!
            do {
                let got = try JSONWriter.encode(parsed, dialect)
                #expect(expected.bytes == got,
                        "\(c) [\(name)]\n python: \(String(decoding: expected.bytes ?? [], as: UTF8.self))\n swift:  \(String(decoding: got, as: UTF8.self))")
            } catch {
                #expect(expected.error == error.description, "\(c) [\(name)]")
            }
            checked += 1
        }
    }
    #expect(checked > 400)
}

@Test func floatsAsPythonReprs() throws {
    let text = try String(contentsOf: fixtureDir.appendingPathComponent("floats.txt"),
                          encoding: .ascii)
    var n = 0, bad: [String] = []
    for line in text.split(separator: "\n") {
        let parts = line.split(separator: " ")
        let x = Double(bitPattern: UInt64(parts[0], radix: 16)!)
        let got = PythonFloat.repr(x)
        if got != parts[1] { bad.append("\(parts[0]): python \(parts[1]), swift \(got)") }
        n += 1
    }
    #expect(n > 30_000)
    #expect(bad.isEmpty, "\(bad.count) differ, first: \(bad.prefix(10))")
}

@Test func codePointOrderIsNotSwiftStringOrder() {
    // Canonically equivalent: Swift's == calls them equal, Python's sort does not.
    let composed = JSONString("\u{e9}"), decomposed = JSONString("e\u{301}")
    #expect(JSONString.pythonLess(decomposed, composed))
    #expect(!JSONString.pythonLess(composed, decomposed))
    // A non-BMP character sorts after U+FFFF by code point, before it in UTF-16.
    #expect(JSONString.pythonLess(JSONString("\u{ffff}"), JSONString("\u{1F600}")))
}

@Test func repeatedKeyKeepsFirstPositionAndLastValue() throws {
    let v = try JSONParser.parse(#"{"a":1,"b":2,"a":3}"#)
    #expect(try JSONWriter.string(v, .requestBody) == #"{"a": 3, "b": 2}"#)
}

@Test func sha256() {
    #expect(Digest.sha256Hex(Array("abc".utf8))
            == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
}
