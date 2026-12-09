// The adapter over the core's read client: the name it shows, and how a failed read reads.
import Testing
import WanderModel
import WanderRead
@testable import Wanderfill

@Suite struct LiveReadsTests {
    @Test func theNameIsFirstAndLast() {
        let data = JSONObject([("user_data", .object(JSONObject([
            ("first_name", .string(JSONString(" Ada "))), ("last_name", .string(JSONString("Byron"))),
        ])))])
        #expect(LiveReads.name(data) == "Ada Byron")
    }

    @Test func aMissingNameIsEmptyNotGuessed() {
        #expect(LiveReads.name(JSONObject()) == "")
        let blank = JSONObject([("user_data", .object(JSONObject([
            ("first_name", .string(JSONString(""))), ("last_name", .null),
        ])))])
        #expect(LiveReads.name(blank) == "")
    }

    @Test func aRefusedTokenAndNoConnectionAreTheirOwnEndings() {
        #expect(LiveReads.failure(ReadError(.auth, "x")) == .refused)
        #expect(LiveReads.failure(ReadError(.transport, "x")) == .offline)
        for kind in [ReadError.Kind.api, .unproven, .unreadable, .malformed, .local] {
            #expect(LiveReads.failure(ReadError(kind, "x")) == .failed)
        }
    }

    @Test func aTokenTooShortNeverLeavesTheDevice() async throws {
        // Token(parsing:) refuses under 8 characters, before any client is made.
        #expect(Token(parsing: "1234567") == nil)
    }
}
