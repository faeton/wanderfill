// Sign-in and the token (section 12). No network: the reads are stubs. The Keychain tests
// use their own service name, never the app's item.
import Foundation
import Testing
@testable import Wanderfill

private let made = "0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0"  // made up, not a token

@Suite struct TokenTests {
    @Test func everyWayOfPrintingItIsRedacted() throws {
        let token = try #require(Token(parsing: made))
        var dumped = ""
        dump(token, to: &dumped)
        for text in [String(describing: token), String(reflecting: token), "\(token)", dumped,
                     String(describing: [token]), String(describing: Optional(token))] {
            #expect(!text.contains(made), "\(text.count) chars leaked")
            #expect(!text.contains("0f1e2d3c"))
        }
    }

    @Test func aPasteKeepsItsTokenAndLosesItsNewline() throws {
        #expect(try #require(Token(parsing: " \(made)\n")).reveal() == made)
    }

    @Test(arguments: ["", "short", "has space inside-0f1e2d3c", "\"\(made)\"",
                      "null", String(repeating: "a", count: 257), "tökén-0f1e2d3c-4b5a"])
    func notATokenIsRefused(_ text: String) {
        #expect(Token(parsing: text) == nil)
    }
}

@Suite struct LoginHostTests {
    @Test(arguments: ["https://nomadmania.com/", "https://nomadmania.com/login/",
                      "https://www.nomadmania.com/profile/1", "https://NomadMania.com/x"])
    func theSiteIsATokenOrigin(_ text: String) {
        #expect(LoginHosts.isTokenOrigin(URL(string: text)))
    }

    @Test(arguments: ["http://nomadmania.com/", "https://nomadmania.com:8443/",
                      "https://nomadmania.com.evil.example/", "https://evil.example/nomadmania.com",
                      "https://maps.nomadmania.travel/", "https://accounts.google.com/",
                      "https://user@nomadmania.com/", "about:blank", "file:///etc/hosts"])
    func nothingElseIs(_ text: String) {
        #expect(!LoginHosts.isTokenOrigin(URL(string: text)))
    }

    @Test func theMainFrameMayShowABlankPageButReadsNoTokenThere() {
        #expect(LoginHosts.mainFrameMayLoad(URL(string: "about:blank")))
        #expect(!LoginHosts.mainFrameMayLoad(URL(string: "https://www.facebook.com/")))
        #expect(!LoginHosts.mainFrameMayLoad(nil))
    }
}

@Suite(.serialized) struct TokenStoreTests {
    let store = TokenStore(service: "com.faeton.wanderfill.tests.\(UUID().uuidString)")

    @Test func absentIsSignedOutNotAnError() throws {
        #expect(try store.account() == nil)
        #expect(try store.token() == nil)
        try store.forget()
    }

    @Test func savedReadsBackAndForgetsCleanly() throws {
        let token = try #require(Token(parsing: made))
        try store.save(token, for: Account(id: 42, name: "Somebody"))
        #expect(try store.account() == Account(id: 42, name: "Somebody"))
        #expect(try store.token() == token)
        try store.save(token, for: Account(id: 43, name: "Other"))
        #expect(try store.account() == Account(id: 43, name: "Other"))
        try store.forget()
        #expect(try store.account() == nil)
    }
}

private struct Stub: AccountReads {
    let answer: Result<Account, ReadFailure>
    func whoami(_ token: Token) async throws(ReadFailure) -> Account { try answer.get() }
    func regionMarks(_ token: Token) async throws(ReadFailure) -> RegionMarks { throw .unavailable }
    func seriesTickCounts(_ token: Token) async throws(ReadFailure) -> [Int: Int]? { nil }
    func listedSeries(_ token: Token) async -> Set<Int> { [] }
    func seriesTicks(_ token: Token, only: Set<Int>?) async throws(ReadFailure) -> SeriesTicks {
        throw .unavailable
    }
    var isFake: Bool { false }
}

@MainActor @Suite(.serialized) struct SignInFlowTests {
    let store = TokenStore(service: "com.faeton.wanderfill.tests.\(UUID().uuidString)")

    private func settle(_ flow: SignInFlow) async {
        for _ in 0..<100 where flow.step == .checking { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test(arguments: [(ReadFailure.offline, SignInEnding.offline), (.refused, .refused),
                      (.unavailable, .unavailable), (.failed, .failed)])
    func aFailedCheckSavesNothing(_ failure: ReadFailure, _ ending: SignInEnding) async throws {
        let flow = SignInFlow(reads: Stub(answer: .failure(failure)), store: store)
        flow.received(try #require(Token(parsing: made)))
        await settle(flow)
        #expect(flow.step == .choose)
        #expect(flow.ending == ending)
        #expect(try store.account() == nil)
    }

    @Test func notMineSavesNothingAndYesSaves() async throws {
        let me = Account(id: 7, name: "Me")
        let flow = SignInFlow(reads: Stub(answer: .success(me)), store: store)
        flow.received(try #require(Token(parsing: made)))
        await settle(flow)
        #expect(flow.step == .confirm(me))
        flow.end(.notMine)
        #expect(try store.account() == nil)
        // A "yes" after "no" has no token left to save.
        #expect(flow.confirmed(me) == nil)
        #expect(try store.account() == nil)

        flow.received(try #require(Token(parsing: made)))
        await settle(flow)
        #expect(flow.confirmed(me) == me)
        #expect(try store.account() == me)
        try store.forget()
    }

    @Test func somethingThatIsNotATokenNeverReachesTheServer() {
        let flow = SignInFlow(reads: Stub(answer: .success(Account(id: 1, name: "x"))),
                              store: store)
        flow.pasted("not a token at all", changeCount: -1)
        #expect(flow.ending == .notAToken)
        flow.pasted(nil, changeCount: -1)
        #expect(flow.step == .choose)
    }

    @Test func cancellingWhileCheckingIgnoresTheLateAnswer() async throws {
        let flow = SignInFlow(reads: Stub(answer: .success(Account(id: 1, name: "x"))),
                              store: store)
        flow.received(try #require(Token(parsing: made)))
        flow.end(.cancelled)
        try await Task.sleep(for: .milliseconds(100))
        #expect(flow.step == .choose)
        #expect(flow.ending == .cancelled)
    }
}
