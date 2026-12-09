// The app's one seam to the reads: `LiveReads` (LiveReads.swift) over the Swift core's read
// client. `-fakeReads YES` (debug builds only) swaps in made-up answers, to lay out the
// screens that need an account; every one of them says "fake" where it is shown.
// `UnavailableReads` answers every read with "not in this build", for previews.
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

    var sentence: String {
        switch self {
        case .offline: "no connection"
        case .refused: "NomadMania refused the token"
        case .unavailable: "not in this build"
        case .failed: "could not be read"
        }
    }
}

protocol AccountReads: Sendable {
    /// `user/status-quick`, as `wanderfill whoami` asks it: the account the token belongs to.
    func whoami(_ token: Token) async throws(ReadFailure) -> Account
    /// The visited regions, the catalogue's names and every series' ticks, for the map.
    func marks(_ token: Token) async throws(ReadFailure) -> ProfileMarks
    /// Whether these answers are made up. Shown wherever an answer is.
    var isFake: Bool { get }
}

struct UnavailableReads: AccountReads {
    func whoami(_ token: Token) async throws(ReadFailure) -> Account { throw .unavailable }
    func marks(_ token: Token) async throws(ReadFailure) -> ProfileMarks { throw .unavailable }
    var isFake: Bool { false }
}

#if DEBUG
struct FakeReads: AccountReads {
    func whoami(_ token: Token) async throws(ReadFailure) -> Account {
        try? await Task.sleep(for: .milliseconds(600))
        return Account(id: 0, name: "Fake account")
    }
    func marks(_ token: Token) async throws(ReadFailure) -> ProfileMarks {
        ProfileMarks(visitedRegions: [], regionNames: [:], ticked: [], seriesNotRead: [])
    }
    var isFake: Bool { true }
}
#endif

enum Reads {
    static func make() -> any AccountReads {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "fakeReads") { return FakeReads() }
        #endif
        return LiveReads()
    }
}

/// The app's `Account` under a name the core's own `Account` (and its `Wanderfill` enum)
/// cannot shadow, for LiveReads.swift.
typealias AppAccount = Account
