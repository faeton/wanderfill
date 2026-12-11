#if DEBUG
import CoreLocation
import Foundation

/// What a revised KML would change in the trip on this phone, worked out before anything
/// is saved: a pure function of the active plan, the saved state and the incoming plan.
///
/// Everything is matched by the stable IDs `RideData.swift` makes: a place's ID (a
/// NomadMania series/item pair, a `place id:` marker, else a hash of its name and pin),
/// and a stop's ID, the sorted join of its places' IDs.
///
/// **The regrouping rule.** A stop's ID changes when a place joins or leaves it, so a stop
/// the agent regrouped would silently lose its Done, its day and its alert history if the
/// state stayed keyed by the old ID. Instead the state follows the places:
///
/// - The new stop's *sources* are the active stops that held any of its places.
/// - **Progress** (Done / Later / To go) carries only when every source had the same
///   progress and the new stop has no place that is new to the trip. A stop split in two
///   keeps Done in both halves; two Done stops merged are Done. Done merged with To go, or
///   Done with a new place added, becomes To go: the owner has not done that whole stop,
///   and an unwanted alert costs less than a stop wrongly muted. The preview says so.
/// - **Alert history** follows the same rule: if any part was never alerted, it may alert.
/// - **Day**: the owner's assignment carries only when every source had one and they agree;
///   otherwise the stop takes the file's day, else the first day.
/// - The sources' own entries stay in `ride-state.json` untouched, like the entries of
///   stops that are gone, so a later file that brings the old grouping back gets them back.
/// - Anything else keyed by a stop's ID (a later lane's photos) should follow
///   `regrouped`: new stop ID → the source stop IDs it took its state from.
///
/// **Days.** The owner's assignment (`saved.days`) wins over the file's day marker unless
/// `useFileDays` is chosen; a stop without either is on the first day. A stop whose day
/// changes through the import is treated as if the owner had moved it: its alert history
/// is cleared and Later becomes To go, as `RideModel.assign` does.
struct RidePlanDiff {
    enum Change: Equatable {
        case renamed(from: String)
        /// The furthest any of its places moved, in metres (5 m and more).
        case moved(metres: Int)
        case notes
        /// Its position among the stops that are in both files changed: order numbers.
        case reordered(from: Int, to: Int)
        /// Made from other stops: their names, the places that left them, the places new to the trip.
        case regrouped(from: [String], left: [String], joined: [String])
        /// The day it is on changes: day indexes, 0 or 1.
        case day(from: Int, to: Int)
    }
    enum State: Equatable {
        /// Nothing saved: To go.
        case fresh
        /// The same stop: as it was.
        case kept(RideProgress)
        /// Not in the active trip, but its state was kept from an earlier file.
        case restored(RideProgress)
        /// Regrouped, and the sources agreed: their progress.
        case carried(RideProgress)
        /// Regrouped, and the sources disagreed or a place is new: To go. What they had.
        case reset(was: [RideProgress])
        /// Its day changes through this import, so Later becomes To go (as a move by hand does).
        case laterMoved

        /// The progress the stop has after Save: always what `RidePlanDiff.saved` holds.
        var progress: RideProgress {
            switch self {
            case .fresh, .reset, .laterMoved: .pending
            case .kept(let value), .restored(let value), .carried(let value): value
            }
        }
    }
    enum DaySource: Equatable { case owner, file, first }
    struct Entry: Identifiable {
        let id: String
        let order: Int
        let name: String
        let isReference: Bool
        let changes: [Change]
        let state: State
        /// 0 or 1: the trip's first or second day. For a gone stop, the day it had.
        let day: Int
        let daySource: DaySource
        /// What the file says, 0 or 1, when it differs from `day` (the owner's choice won).
        let fileDayOverruled: Int?
    }

    let isFirst: Bool
    /// The incoming plan has the same content as the active one. The saved state may still
    /// change (the file's days chosen); `changesNothing` is the whole answer.
    let identical: Bool
    /// Saving would leave both the plan and the saved state exactly as they are.
    let changesNothing: Bool
    let added: [Entry], changed: [Entry], unchanged: [Entry]
    /// Active stops none of whose places are in the incoming file. Their saved state stays.
    let gone: [Entry]
    /// New stop ID → the active stop IDs its state was taken from.
    let regrouped: [String: [String]]
    /// Whether the file names a day that differs from an owner's assignment.
    let fileDaysDiffer: Bool
    /// The saved state to write if this import is saved.
    let saved: RideSavedState
    /// The state to write *before* the new KML, so that a save interrupted between the two
    /// files leaves something that reads correctly with either plan: `saved`'s entries for
    /// stops that are not in the active plan (regrouped and new stops), and the active
    /// plan's own entries exactly as they were. With the old KML it reads as before (the old
    /// plan never looks up the new IDs); with the new KML the regrouped stops already carry
    /// their progress, and only the day-move side effects on unchanged stop IDs are missing.
    let interim: RideSavedState

    /// All incoming stops in the file's order, with what happens to each.
    var incoming: [Entry] { (added + changed + unchanged).sorted { $0.order == $1.order ? $0.id < $1.id : $0.order < $1.order } }

    static let movedThreshold = 5.0

    init(active: RidePlan?, saved: RideSavedState, incoming plan: RidePlan,
         tripDays: [String], useFileDays: Bool) {
        var state = saved
        let ownerDay: (String) -> Int? = { id in saved.days[id].flatMap { tripDays.firstIndex(of: $0) } }
        let progress: (String) -> RideProgress = { saved.progress[$0] ?? .pending }
        let oldStops = active?.stops ?? []
        let newStops = plan.stops
        let oldByID = Dictionary(uniqueKeysWithValues: oldStops.map { ($0.id, $0) })
        var stopOfPlace: [String: RideStop] = [:]
        for stop in oldStops { for place in stop.places { stopOfPlace[place.id] = stop } }
        let oldPlaces = Dictionary(uniqueKeysWithValues: (active?.places ?? []).map { ($0.id, $0) })
        let newPlaceIDs = Set(plan.places.map(\.id))
        let reordered = Self.reordered(old: oldStops, new: newStops)

        var added: [Entry] = [], changed: [Entry] = [], unchanged: [Entry] = []
        var regrouped: [String: [String]] = [:]
        var differ = false
        for stop in newStops {
            var changes: [Change] = []
            let entryState: State
            var owner: Int?
            var before: Int?
            if let old = oldByID[stop.id] {
                if old.name != stop.name { changes.append(.renamed(from: old.name)) }
                entryState = saved.progress[stop.id].map { .kept($0) } ?? .fresh
                owner = ownerDay(stop.id)
                before = owner ?? old.fileDay.map { $0 - 1 } ?? 0
            } else {
                let sources = Self.unique(stop.places.compactMap { stopOfPlace[$0.id] })
                if sources.isEmpty {
                    entryState = saved.progress[stop.id].map { .restored($0) } ?? .fresh
                    owner = ownerDay(stop.id)
                } else {
                    let joined = stop.places.filter { stopOfPlace[$0.id] == nil }
                    let mine = Set(stop.places.map(\.id))
                    let left = sources.flatMap(\.places).filter { !mine.contains($0.id) }
                    changes.append(.regrouped(from: sources.map(\.name), left: left.map(\.displayName),
                                              joined: joined.map(\.displayName)))
                    regrouped[stop.id] = sources.map(\.id)
                    let was = sources.map { progress($0.id) }
                    if joined.isEmpty && Set(was).count == 1 {
                        entryState = .carried(was[0])
                        state.progress[stop.id] = was[0]
                    } else {
                        entryState = was.allSatisfy { $0 == .pending } ? .carried(.pending) : .reset(was: was)
                        state.progress[stop.id] = .pending
                    }
                    if joined.isEmpty && sources.allSatisfy({ saved.notified.contains($0.id) }) {
                        state.notified.insert(stop.id)
                    } else {
                        state.notified.remove(stop.id)
                    }
                    let days = sources.map { ownerDay($0.id) }
                    if let first = days.first ?? nil, days.allSatisfy({ $0 == first }) {
                        owner = first; state.days[stop.id] = tripDays[first]
                    } else {
                        state.days[stop.id] = nil
                    }
                    let effective = sources.map { ownerDay($0.id) ?? $0.fileDay.map { $0 - 1 } ?? 0 }
                    if Set(effective).count == 1 { before = effective[0] }
                }
            }
            for place in stop.places {
                guard let old = oldPlaces[place.id] else { continue }
                if Self.normalizedNotes(old.notes) != Self.normalizedNotes(place.notes) {
                    if !changes.contains(.notes) { changes.append(.notes) }
                }
            }
            let metres = stop.places.compactMap { place in
                oldPlaces[place.id].map { $0.coordinate.location.distance(from: place.coordinate.location) }
            }.max() ?? 0
            if metres >= Self.movedThreshold { changes.append(.moved(metres: Int(metres.rounded()))) }
            if let move = reordered[stop.id] { changes.append(.reordered(from: move.from, to: move.to)) }

            let file = stop.fileDay.map { $0 - 1 }
            let day: Int, source: DaySource
            var overruled: Int?
            if let file, useFileDays || owner == nil {
                day = file; source = .file
                if let owner, owner != file { state.days[stop.id] = nil }
            } else if let owner {
                day = owner; source = .owner
                if let file, file != owner { overruled = file }
            } else {
                day = 0; source = .first
            }
            if let file, let owner, file != owner { differ = true }
            if let before, before != day {
                changes.append(.day(from: before, to: day))
                state.notified.remove(stop.id)
                if state.progress[stop.id] == .later { state.progress[stop.id] = .pending }
            }
            // The row says what Save leaves, not what the stop had before the day moved.
            let final = state.progress[stop.id] ?? .pending
            let shown: State = entryState.progress == final ? entryState : (final == .pending ? .laterMoved : .kept(final))
            let entry = Entry(id: stop.id, order: stop.order, name: stop.name, isReference: stop.isReference,
                              changes: changes, state: shown, day: day, daySource: source,
                              fileDayOverruled: overruled)
            if oldByID[stop.id] == nil && regrouped[stop.id] == nil { added.append(entry) }
            else if changes.isEmpty { unchanged.append(entry) }
            else { changed.append(entry) }
        }
        let gone = oldStops.filter { stop in !stop.places.contains { newPlaceIDs.contains($0.id) } }.map { stop in
            let day = ownerDay(stop.id) ?? stop.fileDay.map { $0 - 1 } ?? 0
            return Entry(id: stop.id, order: stop.order, name: stop.name, isReference: stop.isReference, changes: [],
                         state: saved.progress[stop.id].map { .kept($0) } ?? .fresh, day: day,
                         daySource: ownerDay(stop.id) != nil ? .owner : .first, fileDayOverruled: nil)
        }
        isFirst = active == nil
        identical = active == plan
        self.added = added; self.changed = changed; self.unchanged = unchanged; self.gone = gone
        self.regrouped = regrouped; fileDaysDiffer = differ
        self.saved = isFirst ? saved : state
        changesNothing = !isFirst && identical && Self.same(state, saved)
        var interim = saved
        let activeIDs = Set(oldStops.map(\.id))
        for stop in newStops where !activeIDs.contains(stop.id) {
            interim.progress[stop.id] = state.progress[stop.id]
            interim.days[stop.id] = state.days[stop.id]
            if state.notified.contains(stop.id) { interim.notified.insert(stop.id) } else { interim.notified.remove(stop.id) }
        }
        self.interim = isFirst ? saved : interim
    }

    /// The parts of the saved state an import can change.
    static func same(_ a: RideSavedState, _ b: RideSavedState) -> Bool {
        a.progress == b.progress && a.notified == b.notified && a.days == b.days
    }

    /// Stops in both files whose place among them changed: the ones outside the longest
    /// run that kept its relative order, so one inserted stop does not mark all after it.
    private static func reordered(old: [RideStop], new: [RideStop]) -> [String: (from: Int, to: Int)] {
        let oldIndex = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1.id, $0) })
        let common = new.filter { oldIndex[$0.id] != nil }
        let sequence = common.map { oldIndex[$0.id]! }
        guard sequence.count > 1 else { return [:] }
        var length = Array(repeating: 1, count: sequence.count), previous = Array(repeating: -1, count: sequence.count)
        for i in sequence.indices {
            for j in 0..<i where sequence[j] < sequence[i] && length[j] + 1 > length[i] {
                length[i] = length[j] + 1; previous[i] = j
            }
        }
        var kept = Set<Int>()
        var cursor = length.indices.max { length[$0] < length[$1] } ?? -1
        while cursor >= 0 { kept.insert(cursor); cursor = previous[cursor] }
        var result: [String: (from: Int, to: Int)] = [:]
        for (i, stop) in common.enumerated() where !kept.contains(i) {
            result[stop.id] = (old[sequence[i]].order, stop.order)
        }
        return result
    }

    /// Notes without the stop number and the markers, which change with every reorder.
    static func normalizedNotes(_ text: String) -> String {
        var value = text
        for pattern in [#"остановка\s+\d+\s+из\s+\d+"#, RideDayMarker.pattern, RideDayMarker.placePattern] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]) else { continue }
            value = re.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "")
        }
        return value.filter { !$0.isWhitespace && !",;·|".contains($0) }
    }
    private static func unique(_ stops: [RideStop]) -> [RideStop] {
        var seen = Set<String>()
        return stops.filter { seen.insert($0.id).inserted }
    }
}

/// What an agent needs to revise the plan, shared as text: each stop's ID, name, day and
/// progress in the imported order, and its places' IDs, names and pins.
///
/// JSON, not KML: it pastes into a chat as one short block, parses without guessing (a
/// KML would bury the state in free-text descriptions the agent must read back), and it
/// cannot be mistaken for a plan and imported. The agent answers with a revised KML.
/// It holds the plan and the owner's own marks only: no position of the owner, no alert
/// history or log, no account data. The only coordinates are the stops' own pins.
struct RideTripStatus: Codable, Equatable {
    struct Place: Codable, Equatable { let id: String; let name: String; let lat: Double; let lon: Double }
    struct Stop: Codable, Equatable {
        let order: Int
        let id: String
        let name: String
        /// 1 or 2.
        let day: Int
        /// "to go", "done" or "later".
        let progress: String
        let places: [Place]
    }
    static let formatName = "wanderfill-trip-status 1"
    static let advice = """
        A trip plan and the traveller's own marks, for revising the plan. Answer with a KML. \
        Keep each place's "(серия N), id M" line, or write "place id: <id>" in its description, \
        so its marks follow it. Put "день 1" / "day 1" or "день 2" / "day 2" beside "остановка N из M".
        """
    let format: String
    let about: String
    let title: String
    /// The trip's two dates, yyyy-MM-dd.
    let days: [String]
    let stops: [Stop]

    init(plan: RidePlan, tripDays: [String], day: (RideStop) -> String, progress: (RideStop) -> RideProgress) {
        format = Self.formatName; about = Self.advice; title = plan.title; days = tripDays
        stops = plan.stops.map { stop in
            Stop(order: stop.order, id: stop.id, name: stop.name,
                 day: (tripDays.firstIndex(of: day(stop)) ?? 0) + 1,
                 progress: Self.word(progress(stop)),
                 places: stop.places.map { Place(id: $0.id, name: $0.name, lat: $0.coordinate.latitude, lon: $0.coordinate.longitude) })
        }
    }
    static func word(_ progress: RideProgress) -> String {
        switch progress { case .pending: "to go"; case .done: "done"; case .later: "later" }
    }
    static func progress(_ word: String) -> RideProgress? {
        switch word { case "to go": .pending; case "done": .done; case "later": .later; default: nil }
    }
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
    static func parse(_ text: String) throws -> RideTripStatus {
        let status = try JSONDecoder().decode(RideTripStatus.self, from: Data(text.utf8))
        guard status.format == formatName else { throw RideImportError("Not a Wanderfill trip status.") }
        return status
    }
    /// What is shared, for the share screen's title line: short, the privacy fact first,
    /// because the sheet cuts it to one line (seen on the iPhone 18 Pro simulator).
    var summary: String {
        "No position or log · \(stops.count) stops, days, Done/Later"
    }
}
#endif
