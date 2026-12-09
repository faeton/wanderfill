// Which series lists to read again, given each series' ticked count and the snapshot.
//
// Reading every series' ticks means one full list per series: 70 requests and about 617 KB
// on 2026-12-09, 30 to 40 s on the owner's phone. `series/get-series-with-group` with
// `group=all` gives every series' ticked count in one answer of about 13 KB
// (docs/nomadmania-api.md, "Ticked counts"). With those counts:
//
// - a series whose count equals the count seen when its list was last read keeps that
//   list's ticks, and says so ("as of"): an untick and a tick in one series keep the
//   count, so this is a reuse of what was read before, never a reading of the server;
// - every other series is read, the series the counts name that `series/get-list` does
//   not (Culinary Delights) included;
// - with no counts, no counts from the last read, or a snapshot over a day old, every
//   series is read.
//
// The count is compared with the count, never with the number of ids kept: the list of
// ticked ids can hold more than the count (World Heritage Sites: 211 ids, 205 counted, on
// 2026-12-09), and comparing those would read it on every launch.
//
// Pure, so that the rule is tested apart from the network (R8: a series that was not
// read is never shown as one with nothing ticked).
import Foundation

enum TickRefresh {
    struct Decision: Equatable, Sendable {
        /// Series to read now; nil means every series.
        var read: Set<Int>?
        /// Series kept from the snapshot.
        var known: [Int: Set<Int>]
        /// The same series: they are "as of" the last full read.
        var fromSnapshot: Set<Int>
    }

    /// How old a snapshot may be before every series is read again.
    static let fullReadEvery: TimeInterval = 24 * 3600

    static func decide(counts: [Int: Int]?, previousCounts: [Int: Int]?,
                       previous: [Int: Set<Int>]?, previousAt: Date?,
                       now: Date = .now) -> Decision {
        let fresh = previousAt.map { now.timeIntervalSince($0) < fullReadEvery } ?? false
        guard let counts, let previousCounts, let previous, fresh else {
            return Decision(read: nil, known: [:], fromSnapshot: [])
        }
        var read = Set<Int>(), known: [Int: Set<Int>] = [:], fromSnapshot = Set<Int>()
        for (series, count) in counts {
            if let before = previous[series], previousCounts[series] == count {
                known[series] = before
                fromSnapshot.insert(series)
            } else {
                read.insert(series)
            }
        }
        return Decision(read: read, known: known, fromSnapshot: fromSnapshot)
    }

    struct Settled: Equatable, Sendable {
        var bySeries: [Int: Set<Int>]
        /// Only beside a list that is in `bySeries`: a series whose list failed keeps no
        /// count, so the next launch reads it again instead of keeping nothing for a day.
        var countsAtRead: [Int: Int]?
        var readAt: [Int: Date]
    }

    /// What is kept after the read: the lists kept and the lists read, the counts beside
    /// them, and each list's own read time.
    static func settle(_ decision: Decision, read: [Int: Set<Int>], counts: [Int: Int]?,
                       previousReadAt: [Int: Date]?, previousFullAt: Date?,
                       now: Date = .now) -> Settled {
        var bySeries = decision.known
        bySeries.merge(read) { _, fresh in fresh }
        var readAt: [Int: Date] = [:]
        for series in bySeries.keys {
            readAt[series] = decision.fromSnapshot.contains(series) && read[series] == nil
                ? (previousReadAt?[series] ?? previousFullAt ?? now) : now
        }
        return Settled(bySeries: bySeries,
                       countsAtRead: counts?.filter { bySeries[$0.key] != nil },
                       readAt: readAt)
    }
}
