// The app's one seam to the reads. The read client itself (`WanderRead`, its transport and
// `whoami`) is built in `swift/` by the agent on Linux; until the app links it, the app runs
// against `UnavailableReads`, which answers every read with "not in this build", so nothing
// is ever shown that the server did not say. `-fakeReads YES` (debug builds only) swaps in
// made-up answers, to lay out the screens that need an account; every one of them says
// "fake" where it is shown.
//
// When `WanderReadKit` is linked, an adapter conforming to `AccountReads` replaces both, and
// nothing in the views changes.
import Foundation

enum ReadFailure: Error, Equatable {
    /// No connection, or the request timed out.
    case offline
    /// The server refused the token (logged out when it was copied, or revoked).
    case refused
    /// This build has no read client yet.
    case unavailable
    /// Anything else: a reply that could not be read, a server error. Not shown verbatim,
    /// since a server's text can echo what was sent.
    case failed
}

protocol AccountReads: Sendable {
    /// `user/status-quick`, as `wanderfill whoami` asks it: the account the token belongs to.
    func whoami(_ token: Token) async throws(ReadFailure) -> Account
    /// Whether these answers are made up. Shown wherever an answer is.
    var isFake: Bool { get }
}

struct UnavailableReads: AccountReads {
    func whoami(_ token: Token) async throws(ReadFailure) -> Account { throw .unavailable }
    var isFake: Bool { false }
}

#if DEBUG
struct FakeReads: AccountReads {
    func whoami(_ token: Token) async throws(ReadFailure) -> Account {
        try? await Task.sleep(for: .milliseconds(600))
        return Account(id: 0, name: "Fake account")
    }
    var isFake: Bool { true }
}
#endif

enum Reads {
    static func make() -> any AccountReads {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "fakeReads") { return FakeReads() }
        #endif
        return UnavailableReads()
    }
}
