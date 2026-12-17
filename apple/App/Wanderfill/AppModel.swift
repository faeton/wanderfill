// State lives outside the views, keyed by ids, so that a change of posture or window
// rebuilds the layout and finds the same selection in its new place (section 11.7).
import CoreLocation
import CoreGraphics
import Observation

enum Tab: String, CaseIterable, Identifiable, Sendable {
    case map
    case fromPhotos
    #if DEBUG
    case trips
    #endif

    var id: String { rawValue }
    var title: String {
        switch self {
        case .map: "Map"
        case .fromPhotos: "From photos"
        #if DEBUG
        case .trips: "Trips"
        #endif
        }
    }
    var symbol: String {
        switch self {
        case .map: "map"
        case .fromPhotos: "photo.on.rectangle"
        #if DEBUG
        case .trips: "point.topleft.down.to.point.bottomright.curvepath"
        #endif
        }
    }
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

/// What the signed-in profile says, for the map. Read in two steps, the regions first (a
/// few requests) and then the ticks of every series (69 of them, slow on a phone), and kept
/// on the device as a snapshot, so the next launch shows the last one at once, with its
/// time, while it is read again. A snapshot is for looking at only: nothing is planned or
/// checked against it. Each part not read is said so, never taken as empty (R8).
struct ProfileMarks: Sendable, Equatable, Codable {
    var visitedRegions: Set<Int>
    var regionNames: [Int: String]
    var regionsReadAt: Date
    /// Ticked objects of every series that was read; nil until the ticks are read.
    var ticked: Set<Int>?
    /// The same, series by series, so that a later launch can keep the series whose ticked
    /// count has not changed (TickRefresh). Nil in snapshots written before 2026-12-09.
    var tickedBySeries: [Int: Set<Int>]?
    /// Series taken from the snapshot at the last read, not read then: they are "as of"
    /// `ticksFullAt`, the last time every series was read.
    var seriesFromSnapshot: Set<Int> = []
    var ticksFullAt: Date?
    /// Each series' ticked count when its list was read (TickRefresh compares with these).
    var countsAtRead: [Int: Int]?

    /// Whether a series' ticks were read. A series the reads never asked about is not
    /// read either: on 2026-12-09 `series/get-list` left out seven series that have
    /// ticks and objects on the map (Culinary Delights, 67, among them), and their objects
    /// were drawn as not ticked (R8). Old snapshots know only `seriesNotRead`.
    /// A snapshot written before 2026-12-09 cannot say which series its reader asked
    /// about, so none counts as read: its ticks still show, and every other object is
    /// "not read" until the next read.
    func hasRead(series: Int) -> Bool { tickedBySeries?[series] != nil }

    /// The series whose ticks were read; empty for an old snapshot (see `hasRead`).
    var seriesRead: Set<Int> { tickedBySeries.map { Set($0.keys) } ?? [] }

    /// When the list a series' ticks come from was read: kept with the series, so that a
    /// list read in an earlier partial refresh says its own time, not the last full read's.
    var seriesReadAt: [Int: Date]?

    /// The time to show for a series' ticks, or nil when they were read at this launch.
    func asOf(series: Int) -> Date? {
        if seriesFromSnapshot.contains(series) {
            return seriesReadAt?[series] ?? ticksFullAt ?? ticksReadAt
        }
        return ticksLive ? nil : (seriesReadAt?[series] ?? ticksReadAt ?? regionsReadAt)
    }
    /// Series whose list did not arrive: their objects are "not read", not "not ticked".
    var seriesNotRead: Set<Int>
    var ticksReadAt: Date?
    /// False for a part that comes from the snapshot rather than from this launch.
    var regionsLive = false
    var ticksLive = false

    enum CodingKeys: String, CodingKey {
        case visitedRegions, regionNames, regionsReadAt, ticked, seriesNotRead, ticksReadAt
        case tickedBySeries, seriesFromSnapshot, ticksFullAt, countsAtRead, seriesReadAt
    }

    init(visitedRegions: Set<Int>, regionNames: [Int: String], regionsReadAt: Date,
         ticked: Set<Int>?, seriesNotRead: Set<Int>, ticksReadAt: Date?) {
        self.visitedRegions = visitedRegions
        self.regionNames = regionNames
        self.regionsReadAt = regionsReadAt
        self.ticked = ticked
        self.seriesNotRead = seriesNotRead
        self.ticksReadAt = ticksReadAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        visitedRegions = try c.decode(Set<Int>.self, forKey: .visitedRegions)
        regionNames = try c.decode([Int: String].self, forKey: .regionNames)
        regionsReadAt = try c.decode(Date.self, forKey: .regionsReadAt)
        ticked = try c.decodeIfPresent(Set<Int>.self, forKey: .ticked)
        seriesNotRead = try c.decode(Set<Int>.self, forKey: .seriesNotRead)
        ticksReadAt = try c.decodeIfPresent(Date.self, forKey: .ticksReadAt)
        tickedBySeries = try c.decodeIfPresent([Int: Set<Int>].self, forKey: .tickedBySeries)
        seriesFromSnapshot = try c.decodeIfPresent(Set<Int>.self, forKey: .seriesFromSnapshot) ?? []
        ticksFullAt = try c.decodeIfPresent(Date.self, forKey: .ticksFullAt)
        countsAtRead = try c.decodeIfPresent([Int: Int].self, forKey: .countsAtRead)
        seriesReadAt = try c.decodeIfPresent([Int: Date].self, forKey: .seriesReadAt)
    }
}

/// The area the map showed last, kept so that each map view opens where it was, also
/// after the app is quit (11.2: "opens on the last place viewed").
struct MapArea: Equatable, Sendable, Codable {
    var south: Double, west: Double, north: Double, east: Double

    /// The Baltic to the Balkans: where the app opens the first time.
    static let start = MapArea(south: 40, west: 8, north: 61, east: 34)

    static func saved() -> MapArea {
        guard let data = UserDefaults.standard.data(forKey: "exploreArea"),
              let area = try? JSONDecoder().decode(MapArea.self, from: data) else { return .start }
        return area
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "exploreArea")
        }
    }
}

/// What is being read for the map now.
enum MarksReading: Equatable, Sendable {
    case idle
    case regions
    case ticks
    case failed(String)
}

/// The snapshot of `ProfileMarks`, one file per account, readable only while unlocked.
enum MarksSnapshot {
    private static func url(_ account: Int) -> URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                                 in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("marks-\(account).json")
    }

    static func load(_ account: Int) -> ProfileMarks? {
        guard let url = url(account), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProfileMarks.self, from: data)
    }

    static func save(_ marks: ProfileMarks, _ account: Int) {
        guard let url = url(account), let data = try? JSONEncoder().encode(marks) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func forget(_ account: Int) {
        if let url = url(account) { try? FileManager.default.removeItem(at: url) }
    }
}

@MainActor
@Observable
final class AppModel {
    #if DEBUG
    /// `-reviewTab YES` (the review cards' UI tests) opens on From photos, so that the map,
    /// which loads online tiles, is never shown.
    var tab: Tab = UserDefaults.standard.bool(forKey: "reviewTab") ? .fromPhotos : .map
    #else
    var tab: Tab = .map
    #endif
    var pick: MapPick?
    var marks: ProfileMarks?
    var marksReading: MarksReading = .idle
    /// Every series object's place, for the groups below z9 (ObjectPlaces).
    let places: ObjectPlaces = {
        let p = ObjectPlaces()
        ObjectPlaces.shared = p
        p.refresh()
        return p
    }()
    /// Bumped to fly the map to `here`.
    var flyRequest = 0
    var here: CLLocationCoordinate2D?
    let location = LocationAsk()
    /// The photo dots on the map (PhotoLayer.swift).
    let photos = PhotoLayerModel()
    var exploreArea: MapArea = .saved() { didSet { exploreArea.save() } }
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
    /// The layout class of the window, for panes that split again in `wide` (section 11.7).
    var layout: LayoutClass = .compact
    #if DEBUG
    /// The review cards (section 11.3): here, so that a fold keeps the card and its answers.
    let review = ReviewModel.fromLaunch()
    #endif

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

    /// Shows the snapshot at once, then reads the regions and then the ticks again.
    /// Every series read again, whatever the counts say: the counts cannot see an untick
    /// and a tick in one series.
    func readEverySeriesAgain() {
        marks?.countsAtRead = nil
        loadMarks()
    }

    func loadMarks() {
        marksTask?.cancel()
        guard let account else { marks = nil; marksReading = .idle; return }
        if marks == nil { marks = MarksSnapshot.load(account.id) }
        marksReading = .regions
        let tokens = self.tokens, reads = self.reads
        marksTask = Task {
            do {
                guard let token = try tokens.token() else { marks = nil; marksReading = .idle; return }
                let regions = try await reads.regionMarks(token)
                guard !Task.isCancelled else { return }
                var m = marks ?? ProfileMarks(visitedRegions: [], regionNames: [:],
                                              regionsReadAt: .now, ticked: nil,
                                              seriesNotRead: [], ticksReadAt: nil)
                m.visitedRegions = regions.visited
                m.regionNames = regions.names
                m.regionsReadAt = .now
                m.regionsLive = true
                marks = m
                marksReading = .ticks
                // One small read of every series' ticked count, where this build can ask it,
                // then only the lists whose count changed (TickRefresh).
                // The map draws the objects of the series in the bundled file only, so only
                // those are read. The others are not places (Milestones), or are made of
                // other series' objects (Top of the tops, -1 and -2: 660 KB for -1), and the
                // V2 answers of all three carry their items in `items1`, which the strict
                // reader does not take (docs/nomadmania-api.md).
                let onMap = await ObjectGroups.seriesOnMap()
                let counts = (try? await reads.seriesTickCounts(token))
                    .flatMap { $0 }
                    .map { all in onMap.isEmpty ? all : all.filter { onMap.contains($0.key) } }
                // A forgotten account or a newer read: send nothing more with this token.
                try Task.checkCancellation()
                var decision = TickRefresh.decide(counts: counts,
                                                  previousCounts: m.countsAtRead,
                                                  previous: m.tickedBySeries,
                                                  previousAt: m.ticksFullAt)
                // A kept series whose catalogue text is not on the device (a new build, or
                // iOS emptied Caches) is read again, once, for its text (ObjectTexts).
                let kept = decision.fromSnapshot
                let noText = await Task.detached(priority: .utility) {
                    kept.filter { !ObjectTexts.has($0) }
                }.value
                if !noText.isEmpty, decision.read != nil {
                    decision.read?.formUnion(noText)
                    decision.fromSnapshot.subtract(noText)
                    for s in noText { decision.known[s] = nil }
                }
                var read: [Int: Set<Int>] = [:], notRead = Set<Int>()
                if decision.read?.isEmpty != true {
                    // With no counts, every series of `series/get-list` and every series
                    // with objects on the map, which the list does not all name.
                    let only: Set<Int>? = if let read = decision.read { read }
                        else if !onMap.isEmpty { onMap }
                        else { await reads.listedSeries(token).union(counts.map { Set($0.keys) } ?? []) }
                    try Task.checkCancellation()
                    let ticks = try await reads.seriesTicks(token, only: only)
                    read = ticks.bySeries
                    notRead = ticks.notRead
                }
                guard !Task.isCancelled, var done = marks else { return }
                let settled = TickRefresh.settle(decision, read: read, counts: counts,
                                                 previousReadAt: m.seriesReadAt,
                                                 previousFullAt: m.ticksFullAt)
                let bySeries = settled.bySeries
                done.tickedBySeries = bySeries
                done.ticked = bySeries.values.reduce(into: Set<Int>()) { $0.formUnion($1) }
                done.seriesNotRead = notRead
                done.seriesFromSnapshot = decision.fromSnapshot
                done.seriesReadAt = settled.readAt
                done.countsAtRead = settled.countsAtRead
                done.ticksReadAt = .now
                if decision.read == nil || decision.fromSnapshot.isEmpty { done.ticksFullAt = .now }
                done.ticksLive = true
                marks = done
                marksReading = .idle
                MarksSnapshot.save(done, account.id)
            } catch is CancellationError {
                return
            } catch let error as KeychainError {
                if !Task.isCancelled { marksReading = .failed("\(error)") }
            } catch let error as ReadFailure {
                if !Task.isCancelled { marksReading = .failed(error.sentence) }
            } catch {
                if !Task.isCancelled { marksReading = .failed("could not be read") }
            }
        }
    }

    /// The status of a region or an object when the map has no marks.
    var fallback: ProfileStatus.Answer {
        if account == nil { return .signIn }
        if case .failed = marksReading { return .notRead }
        return .reading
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
