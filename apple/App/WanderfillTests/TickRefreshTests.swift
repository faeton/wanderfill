import Foundation
import Testing
@testable import Wanderfill

struct TickRefreshTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func withoutCountsEverySeriesIsRead() {
        let d = TickRefresh.decide(counts: nil, previous: [1: [10]], previousAt: now, now: now)
        #expect(d.read == nil)
        #expect(d.known.isEmpty && d.fromSnapshot.isEmpty)
    }

    @Test func zeroIsKnownEmptyAndAnUnchangedCountIsKeptAsSnapshot() {
        let d = TickRefresh.decide(counts: [1: 0, 2: 2, 3: 3, 4: 1],
                                   previous: [2: [20, 21], 3: [30], 1: [99]],
                                   previousAt: now.addingTimeInterval(-3600), now: now)
        #expect(d.known[1] == [])
        #expect(d.known[2] == [20, 21])
        #expect(d.fromSnapshot == [2])
        #expect(d.read == [3, 4])   // a changed count, and a series the snapshot lacks
    }

    @Test func aDayOldSnapshotIsReadAgainWhole() {
        let d = TickRefresh.decide(counts: [2: 2], previous: [2: [20, 21]],
                                   previousAt: now.addingTimeInterval(-25 * 3600), now: now)
        #expect(d.read == [2])
        #expect(d.fromSnapshot.isEmpty)
    }

    @Test func anOldSnapshotDecodesWithoutTheNewFields() throws {
        let old = #"{"visitedRegions":[1],"regionNames":{"1":"A"},"regionsReadAt":0,"ticked":[5],"seriesNotRead":[],"ticksReadAt":0}"#
        let m = try JSONDecoder().decode(ProfileMarks.self, from: Data(old.utf8))
        #expect(m.ticked == [5])
        #expect(m.tickedBySeries == nil)
        #expect(m.seriesFromSnapshot.isEmpty)
    }
}
