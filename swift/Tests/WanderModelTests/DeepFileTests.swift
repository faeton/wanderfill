import Foundation
import Testing
@testable import WanderModel

/// A plan, a list or an answers file nested thousands deep, read from a thread with a Mac's
/// half megabyte of stack (docs/swift-rebuild.md, Phase 3: "A file cannot end the process").
/// Python reads such a file; here it must not end the process either, whether the reader
/// keeps the deep value or refuses it.

/// `depth` arrays around a number.
func nestedJSON(_ depth: Int) -> String {
    String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth)
}

/// Runs `body` on a thread as small as a Mac gives one that is not the main one, and waits.
func onASmallStack(_ body: @escaping @Sendable () -> Void) {
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        body()
        done.signal()
    }
    thread.stackSize = 512 << 10
    thread.start()
    done.wait()
}

/// What the small thread hands back. A deep value it keeps is let go of on `DeepStack`, as
/// whoever holds one must.
final class Kept<T>: @unchecked Sendable {
    var value: T?
    var said: [String] = []

    func drop() {
        let box = self
        DeepStack.run { () in box.value = nil }
    }
}

@Test(arguments: [3000, 9000])
func aDeeplyNestedPlanIsReadOrRefusedOnASmallStack(depth: Int) {
    let deep = nestedJSON(depth)
    let kept = Kept<WirePlan>()
    onASmallStack {
        func said(_ text: String) -> String {
            do throws(PlanLoadError) {
                kept.value = try WirePlan.load(Array(text.utf8), path: "p.json", now: { "t" })
                return "read"
            } catch {
                return error.description
            }
        }
        kept.said.append(said(deep))
        kept.said.append(said(#"{"account": 1, "ops": [{"kind": "x", "junk": \#(deep)}]}"#))
        kept.said.append(said(#"{"account": 1, "basis": \#(deep)}"#))
    }
    #expect(kept.said == [
        "p.json: a plan file is a JSON object, not list",
        "p.json: Op.__init__() got an unexpected keyword argument 'junk'",
        "read",
    ])
    kept.drop()
}

@Test func aPlanNestedPastPythonsLimitIsARecursionErrorOnASmallStack() {
    let kept = Kept<WirePlan>()
    onASmallStack {
        do throws(PlanLoadError) {
            _ = try WirePlan.load(Array(#"{"account": 1, "basis": \#(nestedJSON(9999))}"#.utf8),
                                  path: "p.json")
        } catch {
            if case .uncaught(let e) = error { kept.said.append(e.type) }
        }
    }
    #expect(kept.said == ["RecursionError"])
}

@Test(arguments: [3000, 9000])
func aDeeplyNestedListOrAnswersFileIsReadOrRefusedOnASmallStack(depth: Int) {
    let deep = nestedJSON(depth)
    let kept = Kept<JSONValue>()
    onASmallStack {
        func said(_ text: String) -> String {
            do throws(PlanLoadError) {
                kept.value = try Manifest.jsonOf(Array(text.utf8), path: "a.json", what: "answers file")
                return "read"
            } catch {
                return error.description
            }
        }
        kept.said.append(said(#"{"a": \#(deep), "a": 1}"#))
        kept.said.append(said(#"{"a": \#(deep)}"#))
    }
    #expect(kept.said.count == 2 && kept.said[0].hasPrefix("a.json: not a readable answers file (")
            && kept.said[1] == "read")
    kept.drop()
}
