import Foundation
import Testing
@testable import WanderModel
@testable import WanderRead

/// A reply or a cache file nested thousands deep, read from a thread with a Mac's half
/// megabyte of stack (docs/swift-rebuild.md, Phase 3: "A file cannot end the process").

private func nested(_ depth: Int) -> String {
    String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth)
}

private func onASmallStack(_ body: @escaping @Sendable () -> Void) {
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        body()
        done.signal()
    }
    thread.stackSize = 512 << 10
    thread.start()
    done.wait()
}

private final class Seen: @unchecked Sendable {
    var said: [String] = []
    var kept: [JSONValue] = []

    /// A deep value somebody keeps is let go of on `DeepStack`, as its holder must.
    func drop() {
        let box = self
        DeepStack.run { () in box.kept = [] }
    }
}

@Test(arguments: [3000, 9000])
func aDeeplyNestedReplyIsReadOrRefusedOnASmallStack(depth: Int) throws {
    let token = "synthetic-token-0001"
    let t = try ReadTransport(token: token, wire: ScriptedNothing())
    let deep = nested(depth)
    let seen = Seen()
    onASmallStack {
        for text in [#"{"result": "ERROR", "result_description": "no", "junk": \#(deep)}"#,
                     #"{"result": "OK", "echo": "\#(token)", "junk": \#(deep)}"#]
        {
            do throws(ReadError) {
                seen.kept.append(try t.decoded(Array(text.utf8), for: .status))
                seen.said.append("read")
            } catch {
                seen.said.append(error.message)
            }
        }
    }
    #expect(seen.said == ["user/status: no", "read"])
    if case .object(let o)? = seen.kept.first {
        #expect(o["echo"] == .string(JSONString("<token>")))
    } else {
        Issue.record("no reply kept")
    }
    seen.drop()
}

@Test(arguments: [3000, 9000])
func aDeeplyNestedCacheFileIsReadOnASmallStack(depth: Int) throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("deep-cache-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    let deep = nested(depth)
    func put(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: root + "/" + name))
    }
    try put("catalogue.json", #"{"saved": "never", "data": {"1": \#(deep)}}"#)
    try put("tile-only.json", #"{"ids": [5], "junk": \#(deep)}"#)
    try put("visits-7.json", #"{"5": {"rows": \#(deep), "summary": [], "saved": "never"}}"#)
    let cache = ReadCache(root: root)
    let seen = Seen()
    onASmallStack {
        seen.said.append(cache.catalogue() == nil ? "no catalogue" : "a catalogue")
        seen.said.append("\(cache.tileOnlyIDs().sorted())")
        seen.said.append("\(cache.visits(7, [5: []]).count) regions")
    }
    #expect(seen.said == ["no catalogue", "[5]", "0 regions"])
}
