// The review cards' model (docs/swift-rebuild.md, section 11.3): which cards there are, which
// is open, what the owner has answered, and the one way an answer is kept, through the core's
// own writer (`TripAsk.record`, `SeriesAsk.record`, the writer `answer` uses: under its lock,
// read back before the file is replaced). It lives in `AppModel`, so a fold (a change of
// window size) loses nothing (section 11.7).
//
// What it never does: choose, suggest or default an answer; change an answer when a card is
// moved to or from; write a held stay's quality before there are words for it; send anything.
#if DEBUG
import Foundation
import Observation
import WanderModel
import WanderReview

/// A card: a stay (by run id), a place between two stays (by cut id), or a series item (by key).
enum CardID: Hashable, Sendable {
    case stay(String)
    case cut(String)
    case item(String)

    var key: String {
        switch self {
        case .stay(let id): "stay:" + id
        case .cut(let id): "cut:" + id
        case .item(let id): "item:" + id
        }
    }
}

struct ReviewGroup: Identifiable {
    let id: String
    let title: String
    let cards: [CardID]
    /// What is in the group and takes no answer, as the page says it.
    let also: [String]
}

/// A stay as `TripAsk.questions` gives it, and the page's words for it.
struct StayQuestion {
    let run: ListedRun
    let status: String
    let takes: [String]
    let needsWords: Bool
    let oneNeedsNoWords: Bool
}

/// The choice the long-list notice offers. None is made for the owner.
enum LongListChoice: String, CaseIterable, Sendable {
    case narrower, sittings, carryOn
}

@MainActor
@Observable
final class ReviewModel {
    // What is loaded.
    private(set) var trips: TripDeck?
    private(set) var series: SeriesDeck?
    /// Why the last list of each kind could not be opened; the list opened before it stays.
    private var problems: [String: String] = [:]
    /// Every load problem there is, shown whether or not cards are loaded.
    var loadProblem: String? {
        let all = ["file", "trips", "series"].compactMap { problems[$0] }
        return all.isEmpty ? nil : all.joined(separator: "\n")
    }

    // Where the owner is: survives a fold, for it is here and not in a view.
    var selected: CardID?
    var factsShown: Set<CardID> = []
    /// The words being typed, by stay id. Not an answer until it is saved.
    var drafts: [String: String] = [:]
    /// A held stay's quality, pressed and not saved: it waits for words (11.3, Saving).
    private(set) var pending: [String: String] = [:]
    /// The last thing the core said of a card (a refusal, in its own words).
    private(set) var notes: [CardID: String] = [:]
    var longList: LongListChoice?

    @ObservationIgnored let photos: ReviewPhotoSource
    @ObservationIgnored let directory: URL

    init(photos: ReviewPhotoSource = PlaceholderPhotos(), directory: URL? = nil) {
        self.photos = photos
        self.directory = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Review", isDirectory: true)
    }

    /// Debug: the lists of a UI test, given in the launch environment as base64
    /// (`WF_REVIEW_TRIPS`, `WF_REVIEW_SERIES`); `-reviewReset YES` starts with no answers file;
    /// `WF_REVIEW_OPEN` opens a card by its key (`stay:ID`, `cut:ID`, `item:KEY`).
    static func fromLaunch() -> ReviewModel {
        let model = ReviewModel()
        let env = ProcessInfo.processInfo.environment
        if UserDefaults.standard.bool(forKey: "reviewReset") {
            try? FileManager.default.removeItem(at: model.directory)
        }
        if let b = env["WF_REVIEW_TRIPS"], let data = Data(base64Encoded: b) {
            model.load(tripList: [UInt8](data), name: "trips.json")
        }
        if let b = env["WF_REVIEW_SERIES"], let data = Data(base64Encoded: b) {
            model.load(seriesList: [UInt8](data), name: "series.json")
        }
        if let key = env["WF_REVIEW_OPEN"] { model.selected = model.queue.first { $0.key == key } }
        if let choice = env["WF_REVIEW_LONG"] { model.longList = LongListChoice(rawValue: choice) }
        return model
    }

    var groups: [ReviewGroup] { (trips?.groups ?? []) + (series?.groups ?? []) }
    var queue: [CardID] { groups.flatMap(\.cards) }
    /// Questions over about twenty: the notice says how many (11.3, Long lists).
    static let longListOver = 20
    var isLong: Bool { queue.count > Self.longListOver }

    // MARK: loading

    func load(tripList bytes: [UInt8], name: String) {
        do {
            let list = try TripList.load(bytes, path: name)
            trips = try TripDeck(list: list, path: answersURL("trips", try list.sha256()).path)
            problems["trips"] = nil
        } catch {
            problems["trips"] = "\(name): \(error)"
        }
    }

    func load(seriesList bytes: [UInt8], name: String) {
        do {
            let list = try SeriesList.load(bytes, path: name)
            series = try SeriesDeck(list: list, path: answersURL("series", list.sha256).path)
            problems["series"] = nil
        } catch {
            problems["series"] = "\(name): \(error)"
        }
    }

    /// A list file, trips or series by what it holds.
    func load(file bytes: [UInt8], name: String) {
        guard case .object(let o)? = try? JSONParser.parse(bytes) else {
            problems["file"] = "\(name): not a list"
            return
        }
        problems["file"] = nil
        if o["candidates"] != nil { load(seriesList: bytes, name: name) } else { load(tripList: bytes, name: name) }
    }

    private func answersURL(_ kind: String, _ sha: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(kind)-\(sha.prefix(12)).answers.json")
    }

    // MARK: moving: never touches an answer

    func open(_ card: CardID?) { selected = card }

    func step(_ by: Int) {
        let q = queue
        guard let s = selected, let i = q.firstIndex(of: s) else { selected = q.first; return }
        let j = i + by
        if q.indices.contains(j) { selected = q[j] }
    }

    var canGoBack: Bool { selected.flatMap { queue.firstIndex(of: $0) }.map { $0 > 0 } ?? false }
    var canGoOn: Bool {
        selected.flatMap { queue.firstIndex(of: $0) }.map { $0 < queue.count - 1 } ?? !queue.isEmpty
    }

    func toggleFacts(_ card: CardID) {
        if factsShown.contains(card) { factsShown.remove(card) } else { factsShown.insert(card) }
    }

    func group(of card: CardID) -> ReviewGroup? { groups.first { $0.cards.contains(card) } }

    // MARK: answering: each press written at once through the core's writer

    /// A quality, `no` or `?` pressed on a stay.
    func press(stay id: String, _ value: String) {
        guard let deck = trips, let q = deck.stays[id], q.takes.contains(value) else { return }
        let card = CardID.stay(id)
        let row = deck.row(id)
        let draft = self.draft(id)
        let wordsOK = deck.wordsUsable(draft)
        let isQuality = value.allSatisfy(\.isNumber)
        if q.status == "held" && isQuality && !(value == Trips.one && q.oneNeedsNoWords) && !wordsOK {
            pending[id] = value  // not saved until there are words
            notes[card] = nil
            return
        }
        var fields: [(String, JSONValue)] = [("a", .string(JSONString(value)))]
        if q.status == "held" && wordsOK && draft != deck.savedWords(row) {
            fields.append(("words", .string(JSONString(draft))))
        }
        // The same press again, with nothing new: the file already says it.
        if fields.allSatisfy({ row[$0.0] == $0.1 }) {
            pending[id] = nil
            return
        }
        let newWords = Trips.says(JSONString(draft)) && draft != deck.savedWords(row)
        let said = deck.words.answerWord(value) + (newWords ? "\n" + draft : "")
        write(card) { try deck.record(said: said, run: id, fields: fields) }
        if notes[card] == nil { pending[id] = nil }
    }

    /// The words in the box: what the owner typed here, else the words the file holds.
    func draft(_ id: String) -> String {
        drafts[id] ?? trips.flatMap { $0.savedWords($0.row(id)) } ?? ""
    }

    /// The words of a stay, saved: with its quality on a held stay, and in `said` beside the
    /// answer there is on any stay. Nothing is written without an answer to go with them on a
    /// stay that takes no words.
    func saveWords(stay id: String) {
        guard let deck = trips, let q = deck.stays[id] else { return }
        let card = CardID.stay(id)
        let draft = self.draft(id)
        if let problem = deck.wordsProblem(draft) {
            notes[card] = problem
            return
        }
        let row = deck.row(id)
        let answer = pending[id] ?? deck.savedAnswer(row)
        var fields: [(String, JSONValue)] = []
        if let answer { fields.append(("a", .string(JSONString(answer)))) }
        if q.status == "held" { fields.append(("words", .string(JSONString(draft)))) }
        guard !fields.isEmpty else { return }
        let said = (answer.map { deck.words.answerWord($0) + "\n" } ?? "") + draft
        write(card) { try deck.record(said: said, run: id, fields: fields) }
        if notes[card] == nil { pending[id] = nil }
    }

    /// "Leave this day out" or "Include this day": a press, and a press again takes it back,
    /// the last day too, as the page's button does.
    func press(day: String, of id: String, kind: String) {
        guard let deck = trips, ["out", "in"].contains(kind) else { return }
        let card = CardID.stay(id)
        let pressed = deck.days(id, kind)
        let label = kind == "out" ? deck.words.leaveDay : deck.words.includeDay
        if pressed.contains(day) {
            let rest = pressed.filter { $0 != day }
            let value: JSONValue = rest.isEmpty ? .null : .array(rest.map { .string(JSONString($0)) })
            write(card) {
                try deck.record(said: "\(label): \(day)" + Self.pressedAgain, run: id,
                                fields: [(kind, value)], replace: true)
            }
        } else {
            write(card) {
                try deck.record(said: "\(label): \(day)", run: id, fields: [(kind, .array([.string(JSONString(day))]))])
            }
        }
    }

    /// "Same trip" or "A new trip starts here".
    func press(cut id: String, _ value: String) {
        guard let deck = trips, ["same", "cut"].contains(value), deck.cutAnswer(id) != value else { return }
        write(.cut(id)) { try deck.record(said: deck.words.cutWord(value), cut: id, value: value) }
    }

    /// `y`, `n` or `q` on a series item.
    func press(item key: String, _ value: String) {
        guard let deck = series, ["y", "n", "q"].contains(value), deck.saved[key] != value else { return }
        write(.item(key)) { try deck.record(said: deck.words.word(value), item: key, value: value) }
    }

    /// "Clear this answer", as on the page: the stay's quality goes, its words and days stay.
    /// Every reply stays, and the press is kept as one more (the core's `record`).
    func clear(stay id: String) {
        guard let deck = trips else { return }
        pending[id] = nil
        guard deck.savedAnswer(deck.row(id)) != nil else { return }
        write(.stay(id)) { try deck.record(said: Self.clearWord, run: id, fields: [("a", .null)], replace: true) }
    }

    func clear(cut id: String) {
        guard let deck = trips, deck.cutAnswer(id) != nil else { return }
        write(.cut(id)) { try deck.record(said: Self.clearWord, cut: id, value: nil) }
    }

    func clear(item key: String) {
        guard let deck = series, deck.saved[key] != nil else { return }
        write(.item(key)) { try deck.record(said: Self.clearWord, item: key, value: nil) }
    }

    func pendingAnswer(_ id: String) -> String? { pending[id] }
    func note(_ card: CardID) -> String? { notes[card] }

    private func write(_ card: CardID, _ body: () throws -> Void) {
        do {
            try body()
            notes[card] = nil
        } catch {
            notes[card] = "\(error)"
        }
    }

    // The app's own words (not the core's): questions for the owner.
    static let pressedAgain = " (pressed again)"
    /// The pages' own button (`trips_page.html`, `review_page.html`).
    static let clearWord = "Clear this answer"
}

// MARK: a trip list and its answers file

@MainActor
@Observable
final class TripDeck {
    let list: TripList
    let words: TripWords
    let path: String
    private(set) var groups: [ReviewGroup] = []
    private(set) var stays: [String: StayQuestion] = [:]
    private(set) var cuts: [String: Boundary] = [:]
    /// The answers file as the core reads it back: `runs`, `cuts` and `said`.
    private(set) var saved = JSONObject()

    init(list: TripList, path: String) throws {
        self.list = list
        self.path = path
        words = try TripWords(list: list)
        let runs = Dictionary(uniqueKeysWithValues: list.runs.map { ($0.id, $0) })
        let order = Dictionary(uniqueKeysWithValues: list.runs.enumerated().map { ($1.id, $0) })
        cuts = Dictionary(uniqueKeysWithValues: list.boundaries.map { ($0.id, $0) })
        // Every question there is: those of the list with nothing answered (`questions`).
        guard case .object(let all) = try TripAsk.questions(list),
              case .array(let groupRows)? = all["groups"] else { return }
        for (n, g) in groupRows.enumerated() {
            guard case .object(let group) = g else { continue }
            var placed: [(Double, CardID)] = []
            var members: [String] = []
            for case .object(let r) in Self.array(group["runs"]) {
                let id = Self.text(r["id"])
                guard let run = runs[id] else { continue }
                stays[id] = StayQuestion(run: run, status: Self.text(r["status"]),
                                         takes: words.takes(id),
                                         needsWords: r["needs_words"] == .bool(true),
                                         oneNeedsNoWords: r["one_needs_no_words"] == .bool(true))
                placed.append((Double(order[id] ?? 0), .stay(id)))
                members.append(id)
            }
            for case .object(let c) in Self.array(group["cuts"]) {
                let id = Self.text(c["id"])
                placed.append((Double(order[Self.text(c["after"])] ?? 0) - 0.5, .cut(id)))
            }
            var also: [String] = []
            for case .object(let a) in Self.array(group["also"]) {
                let id = Self.text(a["id"])
                members.append(id)
                let why = words.whyNot(status: Self.text(a["status"]))
                also.append(words.regionName(id) + (why.isEmpty ? "" : ": " + why))
            }
            members.sort { (order[$0] ?? 0) < (order[$1] ?? 0) }
            groups.append(ReviewGroup(id: "trips-\(n)", title: words.tripHead(runs: members),
                                      cards: placed.sorted { $0.0 < $1.0 }.map(\.1), also: also))
        }
        try reload()
    }

    static func array(_ v: JSONValue?) -> [JSONValue] { if case .array(let a)? = v { a } else { [] } }
    static func text(_ v: JSONValue?) -> String { if case .string(let s)? = v { Py.text(s) } else { "" } }
    static func object(_ v: JSONValue?) -> JSONObject { if case .object(let o)? = v { o } else { JSONObject() } }

    /// What the file holds now, read by the core as the plan will read it.
    func reload() throws {
        guard let data = FileManager.default.contents(atPath: path) else { saved = JSONObject(); return }
        saved = try list.readAnswers([UInt8](data), path: path).answers
    }

    func row(_ id: String) -> JSONObject { Self.object(Self.object(saved["runs"])[id]) }
    func cutAnswer(_ id: String) -> String? {
        let v = Self.object(saved["cuts"])[id]
        return v == nil ? nil : Self.text(v)
    }
    func savedAnswer(_ row: JSONObject) -> String? { row["a"] == nil ? nil : Self.text(row["a"]) }
    func savedWords(_ row: JSONObject) -> String? { row["words"] == nil ? nil : Self.text(row["words"]) }
    func hasWords(_ row: JSONObject) -> Bool { savedWords(row).map { Trips.says(JSONString($0)) } ?? false }
    func days(_ id: String, _ kind: String) -> [String] { Self.array(row(id)[kind]).map { Self.text($0) } }
    /// The owner's replies kept beside this stay's or cut's answer.
    func said(_ id: String) -> [String] { Self.array(Self.object(saved["said"])[id]).map { Self.text($0) } }
    /// What an answer to this stay still lacks (`missing`), empty where nothing.
    func missing(_ id: String) -> [String] {
        guard let run = stays[id]?.run else { return [] }
        return TripAsk.missing(run, row(id))
    }

    func wordsUsable(_ text: String) -> Bool { wordsProblem(text) == nil }
    /// `words_problem` in the core's words, or nil.
    func wordsProblem(_ text: String) -> String? { TripList.wordsProblem(JSONString(text)) }

    func record(said: String, run id: String, fields: [(String, JSONValue)], replace: Bool? = nil) throws {
        let row = row(id)
        let changes = replace ?? fields.contains { key, value in
            guard let was = row[key] else { return false }
            if ["out", "in"].contains(key) { return false }  // a day given adds to those there
            return was != value
        }
        saved = try TripAsk.record(path: path, list: list, said: .string(JSONString(said)),
                                   runs: [(id, JSONObject(fields))], cuts: [], replace: changes)
    }

    /// `value` nil clears the cut's answer.
    func record(said: String, cut id: String, value: String?) throws {
        let was = cutAnswer(id)
        saved = try TripAsk.record(path: path, list: list, said: .string(JSONString(said)), runs: [],
                                   cuts: [(id, value.map { .string(JSONString($0)) } ?? .null)],
                                   replace: was != nil && was != value)
    }
}

// MARK: a series list and its answers file

@MainActor
@Observable
final class SeriesDeck {
    let list: SeriesList
    let words: SeriesWords
    let path: String
    private(set) var groups: [ReviewGroup] = []
    private(set) var items: [String: SeriesCandidate] = [:]
    private(set) var saved: [String: String] = [:]
    private(set) var said: [String: [String]] = [:]

    init(list: SeriesList, path: String) throws {
        self.list = list
        self.path = path
        words = try SeriesWords(list: list)
        let byKey = Dictionary(uniqueKeysWithValues: list.candidates.map { (SeriesList.key($0), $0) })
        // Every item there is, in the order `questions` asks them, with nothing answered.
        guard case .object(let all) = SeriesAsk.questions(list) else { return }
        for case .object(let s) in TripDeck.array(all["series"]) {
            var cards: [CardID] = []
            for case .object(let i) in TripDeck.array(s["items"]) {
                let key = TripDeck.text(i["id"])
                guard let c = byKey[key] else { continue }
                items[key] = c
                cards.append(.item(key))
            }
            guard let first = cards.first, case .item(let key) = first else { continue }
            groups.append(ReviewGroup(id: "series-\(groups.count)", title: words.seriesTitle(key),
                                      cards: cards, also: []))
        }
        try reload()
    }

    func reload() throws {
        guard let data = FileManager.default.contents(atPath: path) else { saved = [:]; said = [:]; return }
        let read = try list.readAnswers([UInt8](data), path: path)
        saved = Dictionary(uniqueKeysWithValues: read.answers.map { ("\($0.key.series):\($0.key.item)", $0.answer) })
        said = Dictionary(uniqueKeysWithValues: read.said.map { ("\($0.key.series):\($0.key.item)", $0.texts) })
    }

    /// `value` nil clears the item's answer.
    func record(said: String, item key: String, value: String?) throws {
        let was = saved[key]
        _ = try SeriesAsk.record(path: path, list: list, said: .string(JSONString(said)),
                                 items: [(key, value.map { .string(JSONString($0)) } ?? .null)],
                                 replace: was != nil && was != value)
        try reload()
    }
}
#endif
