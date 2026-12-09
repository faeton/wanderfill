import Foundation
import WanderModel

// What a map of the profile is painted from, read once, and its form on disk for when
// there is no network (docs/swift-rebuild.md, section 11.2).
//
// One implementation for the iPhone app, the Mac app and the command line: it is an
// extension of `ReadClient`, built from the protocol's own reads, so a live client and a
// client that answers from memory give the same marks from the same answers.
//
// Two things are kept apart throughout (R8):
//
// - a series whose list did not arrive is `notRead`, with the kind of failure. It is never
//   a series with nothing ticked;
// - the list of series itself may not arrive, and then no series is known at all. That is
//   `SeriesMarksList.notRead`, not an empty list.

/// What is marked on the profile: the visited regions, the names of every region, and for
/// each series what is ticked in it, or that it could not be read.
public struct ProfileMarks: Sendable, Equatable {
    /// One series, as `series/get-list` names it, and what `/ajax/V2/` said of it.
    public struct SeriesMarks: Sendable, Equatable, Identifiable {
        public enum State: Sendable, Equatable {
            /// The series' objects, in the server's order, and the ids ticked among them.
            /// A ticked id is not always among the items: the server's two lists are its
            /// own.
            case read(items: [Series.Item], ticked: Set<Int>)
            /// The list did not arrive, and why. Nothing is known of its ticks: its
            /// objects are drawn as "not read", never as unticked.
            case notRead(ReadError.Kind)
        }

        public let id: SeriesID
        public let name: String
        /// How many objects the list of series says it has. Not how many are ticked.
        public let count: Int?
        public let state: State

        public init(id: SeriesID, name: String, count: Int? = nil, state: State) {
            self.id = id
            self.name = name
            self.count = count
            self.state = state
        }

        /// `nil` when the series was not read.
        public var ticked: Set<Int>? {
            if case .read(_, let ticked) = state { return ticked }
            return nil
        }

        /// `nil` when the series was not read.
        public var items: [Series.Item]? {
            if case .read(let items, _) = state { return items }
            return nil
        }

        public var wasRead: Bool { ticked != nil }
    }

    /// Every series, or the reason that not even their list is known.
    public enum SeriesMarksList: Sendable, Equatable {
        case read([SeriesMarks])
        case notRead(ReadError.Kind)
    }

    /// Whether one object is ticked. Three answers and not two.
    public enum Tick: Sendable, Equatable {
        case ticked
        case notTicked
        /// Its series was not read, or is not one the list of series has.
        case unknown
    }

    /// `maps/get-visited-regions-ids-simple`: a region whose best visit is a transit is
    /// not among them.
    public let visitedRegions: Set<RegionID>
    /// Every region the catalogue has.
    public let regions: Set<RegionID>
    /// The catalogue's names. A region with none is in `regions` and not here: it is
    /// shown by its id, never by a guess.
    public let regionNames: [RegionID: String]
    public let series: SeriesMarksList

    public init(visitedRegions: Set<RegionID>, regions: Set<RegionID>,
                regionNames: [RegionID: String], series: SeriesMarksList) {
        self.visitedRegions = visitedRegions
        self.regions = regions
        self.regionNames = regionNames
        self.series = series
    }

    /// The series that were listed, read or not. Empty when the list itself did not
    /// arrive: ask `series` which.
    public var listedSeries: [SeriesMarks] {
        if case .read(let all) = series { return all }
        return []
    }

    /// The series whose list did not arrive, in the order of the list of series.
    public var seriesNotRead: [SeriesID] {
        listedSeries.filter { !$0.wasRead }.map(\.id)
    }

    /// `false` when anything is missing: the list of series, or one series of it.
    public var seriesComplete: Bool {
        if case .read(let all) = series { return all.allSatisfy(\.wasRead) }
        return false
    }

    public func marks(of series: SeriesID) -> SeriesMarks? {
        listedSeries.first { $0.id == series }
    }

    /// The ticked ids of one series; `nil` when it was not read, which is not "none".
    public func ticked(in series: SeriesID) -> Set<Int>? { marks(of: series)?.ticked }

    public func tick(_ item: SeriesItem) -> Tick {
        guard let ticked = ticked(in: item.series) else { return .unknown }
        return ticked.contains(item.item) ? .ticked : .notTicked
    }

    /// Every ticked object of every series that was read. The `series2` tiles give each
    /// object its own id and its series' id, so a layer can be painted from this; an
    /// object of a series in `seriesNotRead` is in neither this nor "not ticked".
    public var tickedObjects: Set<SeriesItem> {
        var out = Set<SeriesItem>()
        for s in listedSeries {
            for item in s.ticked ?? [] { out.insert(SeriesItem(series: s.id, item: item)) }
        }
        return out
    }
}

extension ReadClient {
    /// The marks of the profile, read now: the visited regions, the catalogue, the list
    /// of series, and every series, `atOnce` at a time.
    ///
    /// **What stops it, and what does not.** The visited regions and the catalogue must
    /// both arrive, or this throws and nothing is shown: a map with no fill reads as a
    /// profile with nothing visited. A refused token (`auth`) throws wherever it turns up
    /// first. Anything else about the series is in the result, not thrown: a list of
    /// series that did not arrive is `SeriesMarksList.notRead`, and one series that did
    /// not is `SeriesMarks.State.notRead`, each with the kind of failure, while the
    /// visited fill is still shown.
    ///
    /// **What it costs.** One request for each series: about 617 KB for 69 series on
    /// 2026-12-09, nearly all of it the lists of objects, which arrive whether or not they
    /// are wanted. No lighter read of the ticks is on record (docs/nomadmania-api.md), and
    /// none is guessed at. `only` narrows the read to some series, for a caller that has
    /// the rest in a snapshot; the others are then not in the result at all.
    ///
    /// The series come back in the order of the list of series, whatever order their
    /// answers arrived in. Nothing here is cached and nothing is written.
    public func profileMarks(
        only: Set<SeriesID>? = nil, atOnce: Int = 4,
        progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil
    ) async throws(ReadError) -> ProfileMarks {
        let visited = try await visitedRegionIDs()
        let catalogue = try await regionCatalogue()
        var names: [RegionID: String] = [:]
        for (id, region) in catalogue.regions { if let name = region.name { names[id] = name } }

        let index: SeriesIndex
        do {
            index = try await seriesIndex()
        } catch where error.kind == .auth {
            throw error
        } catch {
            return ProfileMarks(visitedRegions: visited, regions: Set(catalogue.regions.keys),
                                regionNames: names, series: .notRead(error.kind))
        }
        let rows = index.rows.filter { only?.contains($0.id) ?? true }
        var states = [ProfileMarks.SeriesMarks.State?](repeating: nil, count: rows.count)
        var refused: ReadError?
        await withTaskGroup(of: (Int, Result<Series, ReadError>).self) { group in
            var next = 0
            func add() {
                guard next < rows.count else { return }
                let i = next
                let id = rows[i].id
                next += 1
                group.addTask {
                    do throws(ReadError) {
                        return (i, .success(try await self.series(id)))
                    } catch {
                        return (i, .failure(error))
                    }
                }
            }
            for _ in 0..<max(1, atOnce) { add() }
            var done = 0
            for await (i, result) in group {
                switch result {
                case .success(let s): states[i] = .read(items: s.items, ticked: s.ticked)
                case .failure(let e):
                    states[i] = .notRead(e.kind)
                    if e.kind == .auth, refused == nil { refused = e }
                }
                done += 1
                progress?(done, rows.count)
                // After a refusal nothing more is asked: every next answer would be one.
                if refused == nil { add() }
            }
        }
        if let refused { throw refused }
        let series = zip(rows, states).map { row, state in
            ProfileMarks.SeriesMarks(id: row.id, name: row.name, count: row.count,
                                     state: state ?? .notRead(.transport))
        }
        return ProfileMarks(visitedRegions: visited, regions: Set(catalogue.regions.keys),
                            regionNames: names, series: .read(series))
    }
}

// -- on disk ------------------------------------------------------------------------------

/// The marks as they were at one moment, for one account: what an app shows when there is
/// no network, with the time it was read (section 11.2, "offline").
///
/// The marks cannot be had from here without `readAt` beside them, and `account` says
/// whose they are: a snapshot of another account is not this one's profile, and `matches`
/// is asked before one is shown.
///
/// It is a cache of reads and nothing else. Nothing is planned, checked or applied from
/// it (AGENTS.md section 3: never plan against a cached assumption), and it is not a
/// backup: no visit, trip, date or quality is in it.
public struct MarksSnapshot: Sendable, Equatable {
    /// Raised when the form changes. A file of another format is not read as this one.
    public static let format = 1

    public let account: AccountID
    /// When the read that made `marks` began: the marks are at least as old as this.
    public let readAt: Date
    public let marks: ProfileMarks

    public init(account: AccountID, readAt: Date, marks: ProfileMarks) {
        self.account = account
        // Whole seconds: what the file holds, so that a snapshot read back equals itself.
        self.readAt = Date(timeIntervalSince1970: readAt.timeIntervalSince1970.rounded(.down))
        self.marks = marks
    }

    public func matches(_ account: AccountID) -> Bool { self.account == account }

    /// How long ago it was read, never negative: a clock set back is "just now".
    public func age(at now: Date = Date()) -> TimeInterval {
        max(0, now.timeIntervalSince(readAt))
    }

    public struct Unreadable: Error, Sendable, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// The bytes to keep. JSON, the keys sorted, so the same marks give the same file.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Stored(self))
    }

    /// Reads what `encoded` wrote. A file that is not one, of another format, or with an
    /// id repeated, throws `Unreadable`: it is not shown as a profile.
    public init(decoding data: Data) throws(Unreadable) {
        let stored: Stored
        do {
            stored = try JSONDecoder().decode(Stored.self, from: data)
        } catch {
            throw Unreadable(description: "not a snapshot of marks: \(error)")
        }
        guard stored.format == Self.format else {
            throw Unreadable(description: "a snapshot of format \(stored.format), not \(Self.format)")
        }
        account = AccountID(raw: stored.account)
        readAt = Date(timeIntervalSince1970: TimeInterval(stored.read_at))
        var names: [RegionID: String] = [:]
        var regions = Set<RegionID>()
        for r in stored.regions {
            guard regions.insert(RegionID(raw: r.id)).inserted else {
                throw Unreadable(description: "region \(r.id) is in the snapshot twice")
            }
            if let name = r.name { names[RegionID(raw: r.id)] = name }
        }
        let series: ProfileMarks.SeriesMarksList
        if let why = stored.series_not_read {
            guard let kind = ReadError.Kind(rawValue: why) else {
                throw Unreadable(description: "an unknown reason, \(why)")
            }
            series = .notRead(kind)
        } else if let list = stored.series {
            var seen = Set<Int>()
            var out: [ProfileMarks.SeriesMarks] = []
            for s in list {
                guard seen.insert(s.id).inserted else {
                    throw Unreadable(description: "series \(s.id) is in the snapshot twice")
                }
                let state: ProfileMarks.SeriesMarks.State
                if let why = s.not_read {
                    guard let kind = ReadError.Kind(rawValue: why) else {
                        throw Unreadable(description: "an unknown reason, \(why)")
                    }
                    state = .notRead(kind)
                } else if let ticked = s.ticked, let items = s.items {
                    state = .read(items: items.map { .init(id: $0.id, name: $0.name) },
                                  ticked: Set(ticked))
                } else {
                    // Neither read nor said to be unread: not taken for "nothing ticked".
                    throw Unreadable(description: "series \(s.id) has neither its ticks nor a reason")
                }
                out.append(.init(id: SeriesID(raw: s.id), name: s.name, count: s.count, state: state))
            }
            series = .read(out)
        } else {
            throw Unreadable(description: "neither the series nor the reason they are missing")
        }
        marks = ProfileMarks(visitedRegions: Set(stored.visited_regions.map(RegionID.init(raw:))),
                             regions: regions, regionNames: names, series: series)
    }

    /// The form on disk. Names as the Python package spells its files (`snake_case`).
    private struct Stored: Codable {
        struct Region: Codable {
            let id: Int
            let name: String?
        }

        struct Item: Codable {
            let id: Int
            let name: String

            init(id: Int, name: String) {
                self.id = id
                self.name = name
            }

            // `[7, "Reykjavik"]`: there are some 75,000 of them.
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                id = try c.decode(Int.self)
                name = try c.decode(String.self)
            }

            func encode(to encoder: Encoder) throws {
                var c = encoder.unkeyedContainer()
                try c.encode(id)
                try c.encode(name)
            }
        }

        struct OneSeries: Codable {
            let id: Int
            let name: String
            let count: Int?
            let ticked: [Int]?
            let items: [Item]?
            let not_read: String?
        }

        let format: Int
        let account: Int
        let read_at: Int
        let visited_regions: [Int]
        let regions: [Region]
        let series: [OneSeries]?
        let series_not_read: String?

        init(_ s: MarksSnapshot) {
            format = MarksSnapshot.format
            account = s.account.raw
            read_at = Int(s.readAt.timeIntervalSince1970)
            visited_regions = s.marks.visitedRegions.map(\.raw).sorted()
            regions = s.marks.regions.map(\.raw).sorted().map {
                Region(id: $0, name: s.marks.regionNames[RegionID(raw: $0)])
            }
            switch s.marks.series {
            case .notRead(let kind):
                series = nil
                series_not_read = kind.rawValue
            case .read(let all):
                series_not_read = nil
                series = all.map { one in
                    switch one.state {
                    case .notRead(let kind):
                        return OneSeries(id: one.id.raw, name: one.name, count: one.count,
                                         ticked: nil, items: nil, not_read: kind.rawValue)
                    case let .read(items, ticked):
                        return OneSeries(id: one.id.raw, name: one.name, count: one.count,
                                         ticked: ticked.sorted(),
                                         items: items.map { Item(id: $0.id, name: $0.name) },
                                         not_read: nil)
                    }
                }
            }
        }
    }
}

extension ReadClient {
    /// `profileMarks`, with the account it was read for and the time the read began: the
    /// form to keep for when there is no network.
    public func marksSnapshot(
        for account: AccountID, now: Date = Date(), atOnce: Int = 4,
        progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil
    ) async throws(ReadError) -> MarksSnapshot {
        MarksSnapshot(account: account, readAt: now,
                      marks: try await profileMarks(atOnce: atOnce, progress: progress))
    }
}

// -- search -------------------------------------------------------------------------------

extension SearchIndex {
    /// The names in the marks: every region the catalogue names, the countries those
    /// names begin with, and the objects of every series that was read.
    ///
    /// The objects of a series that was not read are not in it, and neither is a region
    /// with no name: a search that finds nothing has not shown that nothing is there.
    /// `marks.seriesNotRead` and `marks.series` say what is missing.
    public init(marks: ProfileMarks, objects: Bool = true) {
        var entries = marks.regionNames.sorted { $0.key.raw < $1.key.raw }
            .map { Entry.region($0.key, $0.value) }
        entries += SearchIndex.countries(fromRegionNames: marks.regionNames)
        if objects {
            for series in marks.listedSeries {
                for item in series.items ?? [] {
                    entries.append(.object(SeriesItem(series: series.id, item: item.id), item.name,
                                           series: series.name))
                }
            }
        }
        self.init(entries)
    }
}
