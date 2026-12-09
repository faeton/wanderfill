// State lives outside the views, keyed by ids, so that a change of posture or window
// rebuilds the layout and finds the same selection in its new place (section 11.7).
import CoreLocation
import CoreGraphics
import Observation

enum Tab: String, CaseIterable, Identifiable, Sendable {
    case map
    case fromPhotos

    var id: String { rawValue }
    var title: String { self == .map ? "Map" : "From photos" }
    var symbol: String { self == .map ? "map" : "photo.on.rectangle" }
}

/// What a tap on the map picked: a region (the tile feature's id) or a series object (the
/// `series2` tile's own properties, which are public and carry its name).
enum MapPick: Identifiable, Hashable, Sendable {
    case region(Int)
    case object(SeriesObject)

    var id: String {
        switch self {
        case .region(let r): "r\(r)"
        case .object(let o): "o\(o.id)"
        }
    }
    var regionID: Int? { if case .region(let r) = self { r } else { nil } }
    var objectID: Int? { if case .object(let o) = self { o.id } else { nil } }
}

/// A series object as its tile describes it. Whether it is ticked comes from the profile.
struct SeriesObject: Hashable, Sendable {
    let id: Int
    let seriesID: Int
    let name: String
    let seriesName: String
    let description: String
    /// `no_visited`: how many members have ticked it. Nil when the tile has no number.
    let visitors: Int?
    let latitude: Double
    let longitude: Double
}

/// What the signed-in profile says, read once per launch for the map. Each part that could
/// not be read is said so, never taken as empty (R8).
struct ProfileMarks: Sendable, Equatable {
    var visitedRegions: Set<Int>
    var regionNames: [Int: String]
    /// Ticked objects of every series that was read.
    var ticked: Set<Int>
    /// Series whose list did not arrive: their objects are "not read", not "not ticked".
    var seriesNotRead: Set<Int>
}

enum MarksState: Equatable, Sendable {
    case signedOut
    case loading
    case loaded(ProfileMarks)
    case failed(String)

    var marks: ProfileMarks? { if case .loaded(let m) = self { m } else { nil } }
}

/// The area the map showed last, kept so that each map view opens where it was.
struct MapArea: Equatable, Sendable {
    var south: Double, west: Double, north: Double, east: Double

    /// The Baltic to the Balkans: where the app opens the first time.
    static let start = MapArea(south: 40, west: 8, north: 61, east: 34)
}

@MainActor
@Observable
final class AppModel {
    var tab: Tab = .map
    var pick: MapPick?
    var marks: MarksState = .signedOut
    /// Bumped to fly the map to `here`.
    var flyRequest = 0
    var here: CLLocationCoordinate2D?
    let location = LocationAsk()
    var exploreArea: MapArea = .start
    var signInShown = false
    var accountShown = false
    /// The signed-in account, from the Keychain item's attributes. Nil when signed out.
    var account: Account?
    /// A Keychain read that failed (not "absent"): the app is then neither signed in nor
    /// signed out, and says so instead of offering a sign-in over the top of it.
    var keychainProblem: KeychainError?
    let tokens = TokenStore.app
    let reads: any AccountReads = Reads.make()
    /// The height of the region sheet over the map in `compact`, 0 when there is none.
    var sheetHeight: CGFloat = 0
    /// Where the window's system UI is, for the controls placed in the corner.
    var chrome: ChromePlacement = .top

    /// Reads the Keychain item's attributes, never the secret.
    func loadAccount() {
        do {
            account = try tokens.account()
            keychainProblem = nil
        } catch {
            account = nil
            keychainProblem = error
        }
        loadMarks()
    }

    private var marksTask: Task<Void, Never>?

    /// Reads the visited regions, the region names and every series' ticks for the map.
    func loadMarks() {
        marksTask?.cancel()
        guard account != nil else { marks = .signedOut; return }
        marks = .loading
        let tokens = self.tokens, reads = self.reads
        marksTask = Task {
            let result: MarksState
            do {
                guard let token = try tokens.token() else { marks = .signedOut; return }
                result = .loaded(try await reads.marks(token))
            } catch let error as KeychainError {
                result = .failed("\(error)")
            } catch let error as ReadFailure {
                result = .failed(error.sentence)
            } catch {
                result = .failed("could not be read")
            }
            if !Task.isCancelled { marks = result }
        }
    }

    /// "Around me": asks for location when in use, on the press only, then flies there.
    func aroundMe() {
        location.locate { [weak self] coordinate in
            guard let self else { return }
            here = coordinate
            flyRequest += 1
        }
    }

    /// What the avatar does: sign in when signed out, the account when signed in or when the
    /// Keychain could not be read.
    func avatarTapped() {
        if account == nil && keychainProblem == nil { signInShown = true } else { accountShown = true }
    }
}
