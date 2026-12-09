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
    /// The visited regions and the catalogue's names, for the map.
    func regionMarks(_ token: Token) async throws(ReadFailure) -> RegionMarks
    /// Each series' ticked count from one request, or nil where this build cannot ask it
    /// yet (the request's parameters are not recorded: docs/nomadmania-api.md).
    func seriesTickCounts(_ token: Token) async throws(ReadFailure) -> [Int: Int]?
    /// The series `series/get-list` names; empty when it could not be read.
    func listedSeries(_ token: Token) async -> Set<Int>
    /// The ticks of the series in `only`, or of every series when it is nil; a series that
    /// did not arrive is in `notRead`.
    func seriesTicks(_ token: Token, only: Set<Int>?) async throws(ReadFailure) -> SeriesTicks
    /// Whether these answers are made up. Shown wherever an answer is.
    var isFake: Bool { get }
}

struct UnavailableReads: AccountReads {
    func whoami(_ token: Token) async throws(ReadFailure) -> Account { throw .unavailable }
    func regionMarks(_ token: Token) async throws(ReadFailure) -> RegionMarks { throw .unavailable }
    func seriesTickCounts(_ token: Token) async throws(ReadFailure) -> [Int: Int]? { nil }
    func listedSeries(_ token: Token) async -> Set<Int> { [] }
    func seriesTicks(_ token: Token, only: Set<Int>?) async throws(ReadFailure) -> SeriesTicks {
        throw .unavailable
    }
    var isFake: Bool { false }
}

#if DEBUG
struct FakeReads: AccountReads {
    func whoami(_ token: Token) async throws(ReadFailure) -> Account {
        try? await Task.sleep(for: .milliseconds(600))
        return Account(id: 0, name: "Fake account")
    }
    func regionMarks(_ token: Token) async throws(ReadFailure) -> RegionMarks {
        RegionMarks(visited: [], names: [:])
    }
    func seriesTickCounts(_ token: Token) async throws(ReadFailure) -> [Int: Int]? { nil }
    func listedSeries(_ token: Token) async -> Set<Int> { [] }
    func seriesTicks(_ token: Token, only: Set<Int>?) async throws(ReadFailure) -> SeriesTicks {
        SeriesTicks(bySeries: [:], notRead: [])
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

struct RegionMarks: Sendable { let visited: Set<Int>; let names: [Int: String] }
struct SeriesTicks: Sendable { let bySeries: [Int: Set<Int>]; let notRead: Set<Int> }
