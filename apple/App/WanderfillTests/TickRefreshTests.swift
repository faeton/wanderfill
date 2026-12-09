import Foundation
import Testing
@testable import Wanderfill

struct TickRefreshTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var hourAgo: Date { now.addingTimeInterval(-3600) }

    @Test func withoutCountsEverySeriesIsRead() {
        let d = TickRefresh.decide(counts: nil, previousCounts: [1: 1], previous: [1: [10]],
                                   previousAt: hourAgo, now: now)
        #expect(d.read == nil && d.known.isEmpty && d.fromSnapshot.isEmpty)
    }

    @Test func withoutTheLastReadsCountsEverySeriesIsRead() {
        let d = TickRefresh.decide(counts: [1: 1], previousCounts: nil, previous: [1: [10]],
                                   previousAt: hourAgo, now: now)
        #expect(d.read == nil)
    }

    @Test func anUnchangedCountKeepsTheSnapshotAndEveryOtherSeriesIsRead() {
        // 22 keeps 3 ids under a count of 2: the count is compared with the count.
        let d = TickRefresh.decide(counts: [22: 2, 3: 3, 67: 60, 9: 0],
                                   previousCounts: [22: 2, 3: 2, 9: 0],
                                   previous: [22: [1, 2, 3], 3: [30, 31], 9: []],
                                   previousAt: hourAgo, now: now)
        #expect(d.known[22] == [1, 2, 3] && d.known[9] == [])
        #expect(d.fromSnapshot == [22, 9])
        #expect(d.read == [3, 67])   // a changed count, and a series never read before
    }

    @Test func aDayOldSnapshotIsReadAgainWhole() {
        let d = TickRefresh.decide(counts: [2: 2], previousCounts: [2: 2], previous: [2: [20, 21]],
                                   previousAt: now.addingTimeInterval(-25 * 3600), now: now)
        #expect(d.read == nil && d.fromSnapshot.isEmpty)
    }

    @Test func anOldSnapshotDecodesWithoutTheNewFields() throws {
        let old = #"{"visitedRegions":[1],"regionNames":{"1":"A"},"regionsReadAt":0,"ticked":[5],"seriesNotRead":[],"ticksReadAt":0}"#
        let m = try JSONDecoder().decode(ProfileMarks.self, from: Data(old.utf8))
        #expect(m.ticked == [5] && m.tickedBySeries == nil && m.countsAtRead == nil)
        #expect(m.seriesFromSnapshot.isEmpty)
    }

    @Test func aListThatFailedKeepsNoCountAndKeptListsKeepTheirOwnTime() {
        let nine = now.addingTimeInterval(-7200), ten = hourAgo
        let decision = TickRefresh.Decision(read: [3, 67], known: [22: [1, 2, 3]],
                                            fromSnapshot: [22])
        let s = TickRefresh.settle(decision, read: [3: [30]],   // 67's list failed
                                   counts: [22: 2, 3: 1, 67: 60],
                                   previousReadAt: [22: ten], previousFullAt: nine, now: now)
        #expect(s.bySeries == [22: [1, 2, 3], 3: [30]])
        #expect(s.countsAtRead == [22: 2, 3: 1])
        #expect(s.readAt[22] == ten && s.readAt[3] == now && s.readAt[67] == nil)
    }
}

struct ObjectTextsTests {
    @Test func htmlBecomesPlainTextAndANameAloneIsNothing() {
        #expect(ObjectTexts.plain("<p>The 65m-tall Minaret&nbsp;of Jam.</p><p>Built c. 1190.</p>",
                                  name: "Jam") == "The 65m-tall Minaret of Jam.\n\nBuilt c. 1190.")
        #expect(ObjectTexts.plain("Santiago: La Chascona", name: "Santiago: La Chascona") == nil)
        #expect(ObjectTexts.plain("Santiago Funicular - Chile", name: "Santiago Funicular") == nil)
        #expect(ObjectTexts.plain("  ", name: "X") == nil && ObjectTexts.plain(nil, name: "X") == nil)
    }
}
