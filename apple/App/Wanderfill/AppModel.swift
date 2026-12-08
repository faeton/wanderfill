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

/// A region picked on the map. Its id is the tile feature's id; its name is not read yet.
struct RegionPick: Identifiable, Hashable, Sendable {
    let id: Int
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
    var region: RegionPick?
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

    /// Reads the Keychain item's attributes, never the secret.
    func loadAccount() {
        do {
            account = try tokens.account()
            keychainProblem = nil
        } catch {
            account = nil
            keychainProblem = error
        }
    }

    /// What the avatar does: sign in when signed out, the account when signed in or when the
    /// Keychain could not be read.
    func avatarTapped() {
        if account == nil && keychainProblem == nil { signInShown = true } else { accountShown = true }
    }
}
