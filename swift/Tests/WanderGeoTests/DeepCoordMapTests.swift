import Foundation
import Testing
@testable import WanderGeo
@testable import WanderModel

/// A coordinate cache nested thousands deep, read from a thread with a Mac's half megabyte
/// of stack: what it cannot use is let go of without ending the process.
@Test(arguments: [3000, 9000])
func aDeeplyNestedCoordinateCacheIsReadOnASmallStack(depth: Int) {
    let deep = String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth)
    final class Seen: @unchecked Sendable {
        var points = -1
        var params = ""
    }
    let seen = Seen()
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        let text = #"{"points": {"1.5,2.5": \#(deep), "3.5,4.5": 7}, "junk": \#(deep)}"#
        seen.points = (try? CoordMap.load(Array(text.utf8)))?.count ?? -1
        seen.params = Py.str(CoordMap.params(Array(text.utf8)))
        done.signal()
    }
    thread.stackSize = 512 << 10
    thread.start()
    done.wait()
    #expect(seen.points == 2 && seen.params == "{}")
}
