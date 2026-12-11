import XCTest
@testable import WanderWatchHost

@MainActor final class RecordingChannel: WatchContextChannel {
    var canSend = false
    var failNext = false
    var sent: [[String: Any]] = []
    struct Refused: Error {}
    func send(_ context: [String: Any]) throws {
        if failNext { failNext = false; throw Refused() }
        sent.append(context)
    }
}

@MainActor final class WatchStopsSenderTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testWaitsForTheSessionThenSendsTheLatestDayOnce() throws {
        let channel = RecordingChannel()
        let sender = WatchStopsSender(channel: channel)
        var day = WatchFixtureDay.day(now: now)
        sender.publish(day)
        day.stops[0].progress = .done
        sender.publish(day)
        XCTAssertTrue(channel.sent.isEmpty, "nothing goes before activation")
        channel.canSend = true
        sender.flush()
        XCTAssertEqual(channel.sent.count, 1, "only the latest state goes")
        XCTAssertEqual(try WatchDay(context: channel.sent[0]), day)
    }

    func testTheSameDayIsNotSentTwiceButAChangeIs() throws {
        let channel = RecordingChannel(); channel.canSend = true
        let sender = WatchStopsSender(channel: channel)
        var day = WatchFixtureDay.day(now: now)
        sender.publish(day)
        day.sentAt = now.addingTimeInterval(60)
        sender.publish(day)
        XCTAssertEqual(channel.sent.count, 1, "a later time alone is no change")
        day.stops[1].progress = .later
        sender.publish(day)
        XCTAssertEqual(channel.sent.count, 2)
        XCTAssertEqual(try WatchDay(context: channel.sent[1]).stops[1].progress, .later)
    }

    func testARefusedSendStaysWaiting() {
        let channel = RecordingChannel(); channel.canSend = true; channel.failNext = true
        let sender = WatchStopsSender(channel: channel)
        sender.publish(WatchFixtureDay.day(now: now))
        XCTAssertNotNil(sender.lastError)
        XCTAssertTrue(channel.sent.isEmpty)
        sender.flush()
        XCTAssertEqual(channel.sent.count, 1)
        XCTAssertNil(sender.lastError)
    }
}
