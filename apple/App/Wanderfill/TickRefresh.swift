// Which series lists to read again, given each series' ticked count and the snapshot.
//
// Reading every series' ticks means one full list per series: 69 requests and about 617 KB
// on 2026-12-09, 30 to 40 s on the owner's phone. The site's Series page shows "ticked /
// total" for every series from one request (`webapi/series/get-series-with-group`,
// docs/nomadmania-api.md). With those counts:
//
// - a series with 0 ticked has nothing ticked, and is not read;
// - a series whose count equals the snapshot's is taken from the snapshot, and says so
//   ("as of"): an untick and a tick in one series keep the count, so this is a reuse of
//   what was read before, never a reading of the server;
// - every other series is read;
// - once a day, and whenever the counts are missing, everything is read.
//
// Pure, so that the rule is tested apart from the network (R8: a series that was not
// read is never shown as one with nothing ticked).
import Foundation

enum TickRefresh {
    struct Decision: Equatable, Sendable {
        /// Series to read now; nil means every series.
        var read: Set<Int>?
        /// Series known without a read: from the counts (0) or from the snapshot.
        var known: [Int: Set<Int>]
        /// Series in `known` that come from the snapshot, not from this launch.
        var fromSnapshot: Set<Int>
    }

    /// How old a snapshot may be before every series is read again.
    static let fullReadEvery: TimeInterval = 24 * 3600

    static func decide(counts: [Int: Int]?, previous: [Int: Set<Int>]?, previousAt: Date?,
                       now: Date = .now) -> Decision {
        guard let counts else { return Decision(read: nil, known: [:], fromSnapshot: []) }
        let fresh = previousAt.map { now.timeIntervalSince($0) < fullReadEvery } ?? false
        var read = Set<Int>(), known: [Int: Set<Int>] = [:], fromSnapshot = Set<Int>()
        for (series, count) in counts {
            if count == 0 {
                known[series] = []
            } else if fresh, let before = previous?[series], before.count == count {
                known[series] = before
                fromSnapshot.insert(series)
            } else {
                read.insert(series)
            }
        }
        return Decision(read: read, known: known, fromSnapshot: fromSnapshot)
    }
}
