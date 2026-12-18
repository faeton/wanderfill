// The words of the review cards, taken from the pages the core ships (section 11.3: "the app
// adds no question and leaves none out"). `trips_page.html` and `review_page.html` keep what
// they say to the owner in a script of their own, "what the page decides, with no document in
// it" (`<script id="logic">`), and the core embeds both pages as `PageTemplate`. This runs
// that script in JavaScriptCore over the data the core makes for the page
// (`TripList.pageData()`, `SeriesList.stored`), so that every label, fact and reason on a card
// is the page's own text, never one written again here.
#if DEBUG
import Foundation
import JavaScriptCore
import WanderModel
import WanderReview

enum ReviewWordsError: Error, CustomStringConvertible {
    case noLogic(String)
    case script(String)

    var description: String {
        switch self {
        case .noLogic(let page): "the logic of \(page) was not found in the core's page"
        case .script(let why): "the page's logic failed: \(why)"
        }
    }
}

/// One page's logic, over one list. Main actor: a `JSContext` is not to be shared.
@MainActor
final class PageLogic {
    private let context: JSContext
    private var failure: String?

    /// `template` is the core's page, `data` the text of the data it is filled with, and
    /// `module` the name the logic script binds (`Trips` or `Review`).
    init(template: String, page: String, data: String, module: String) throws {
        guard let start = template.range(of: "<script id=\"logic\">"),
              let end = template.range(of: "</script>", range: start.upperBound..<template.endIndex)
        else { throw ReviewWordsError.noLogic(page) }
        let script = String(template[start.upperBound..<end.lowerBound])
        guard let context = JSContext() else { throw ReviewWordsError.script("no JavaScript context") }
        self.context = context
        context.exceptionHandler = { [weak self] _, value in
            MainActor.assumeIsolated { self?.failure = value?.toString() ?? "an exception" }
        }
        context.evaluateScript(script + "\n;globalThis.__module = " + module + ";")
        context.evaluateScript("const data = " + data + ";")
        if let failure { throw ReviewWordsError.script(failure) }
    }

    /// A value of an expression over `data` and the module (`M`), as JSON text.
    private func json(_ expression: String) -> Any? {
        failure = nil
        let text = context.evaluateScript("JSON.stringify((() => { const M = globalThis.__module; return "
                                          + expression + "; })())")?.toString()
        guard failure == nil, let text, let bytes = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed])
    }

    /// A text the page says, or "" where the page's logic has none (or failed: then `lastFailure`).
    func text(_ expression: String) -> String { json(expression) as? String ?? "" }
    func texts(_ expression: String) -> [String] { json(expression) as? [String] ?? [] }
    func bool(_ expression: String) -> Bool { json(expression) as? Bool ?? false }
    var lastFailure: String? { failure }

    /// A JavaScript string literal of `s`.
    static func literal(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [s]),
              let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(text.dropFirst().dropLast())
    }
}

/// What `trips_page.html` says of a trip list.
@MainActor
final class TripWords {
    let logic: PageLogic
    /// A run's place in `data.runs`, by its id.
    private let index: [String: Int]
    private let boundaryIndex: [String: Int]

    init(list: TripList) throws {
        logic = try PageLogic(template: PageTemplate.trips, page: "trips_page.html",
                              data: try list.pageDataText(), module: "Trips")
        index = Dictionary(uniqueKeysWithValues: list.runs.enumerated().map { ($1.id, $0) })
        boundaryIndex = Dictionary(uniqueKeysWithValues: list.boundaries.enumerated().map { ($1.id, $0) })
    }

    private func run(_ id: String) -> String { "data.runs[\(index[id] ?? -1)]" }
    private func edge(_ id: String) -> String { "data.boundaries[\(boundaryIndex[id] ?? -1)]" }
    private func q(_ s: String) -> String { PageLogic.literal(s) }

    // The run's card.
    func regionName(_ id: String) -> String { logic.text("M.regionName(data, \(run(id)))") }
    func whenText(_ id: String) -> String { logic.text("M.whenText(\(run(id)))") }
    func runTitle(_ id: String) -> String { logic.text("M.runTitle(data, \(run(id)))") }
    func whyNot(status: String) -> String { logic.text("M.WHY_NOT[\(q(status))] || \"\"") }
    func reasons(_ id: String) -> [String] { logic.texts("\(run(id)).reasons.map((r) => M.plainText(data, r))") }
    func flags(_ id: String) -> [String] { logic.texts("\(run(id)).flags.map((f) => M.plainText(data, f))") }
    func facts(_ id: String) -> [String] { logic.texts("M.facts(data, \(run(id)))") }
    func flightText(_ id: String, _ n: Int) -> String { logic.text("M.flightText(\(run(id)), \(n))") }
    func jumpText(_ id: String, _ n: Int) -> String { logic.text("M.jumpText(\(run(id)), \(n))") }
    /// The flight days a press can leave out, and the days beside a jump it can include.
    func leavable(_ id: String) -> [String] { logic.texts("M.leavable(\(run(id)))") }
    func joinable(_ id: String) -> [String] { logic.texts("M.joinable(\(run(id)))") }
    func takes(_ id: String) -> [String] { logic.texts("M.takes(data, \(run(id)))") }
    func answerable(_ id: String) -> Bool { logic.bool("M.answerable(\(run(id)))") }
    func wordsLabel(_ id: String) -> String { logic.text("M.wordsLabel(data, \(run(id)))") }
    func answerWord(_ value: String) -> String { logic.text("M.answerWord(data, \(q(value)))") }
    func marksNothing(_ value: String) -> Bool { logic.bool("M.marksNothing(data, \(q(value)))") }
    var marksNothingWords: String { logic.text("M.MARKS_NOTHING") }
    /// The lines of `meanings` that are about the qualities below `marks_from`.
    var belowMarks: [String] { logic.texts("M.meanings(data).filter((l) => l.includes(M.MARKS_NOTHING))") }
    var askRun: String { logic.text("M.ASK_RUN") }
    var askFixed: String { logic.text("M.ASK_FIXED") }
    var leaveDay: String { logic.text("M.LEAVE_DAY") }
    var includeDay: String { logic.text("M.INCLUDE_DAY") }
    var moreAbout: String { "More about this stretch" }
    func wordsProblem(_ words: String) -> String { logic.text("M.wordsProblem(data, \(q(words)))") }

    // A boundary's card.
    func edgeQuestion(_ cut: String) -> String {
        logic.text("M.edgeQuestion(data, data.runs[\(boundaryIndex[cut] ?? -1)], data.runs[\((boundaryIndex[cut] ?? -2) + 1)])")
    }
    func edgeNotes(_ cut: String) -> [String] {
        logic.texts("M.edgeNotes(data, \(edge(cut)), data.runs[\((boundaryIndex[cut] ?? -2) + 1)])")
    }
    /// What stands at the place when nothing is pressed, in the page's words (`standingText`),
    /// or "" before a stretch that may not be over, whose note says it.
    func standing(_ cut: String) -> String {
        logic.text("M.standingText(data, \(edge(cut)), data.runs[\((boundaryIndex[cut] ?? -2) + 1)])")
    }
    func cutWord(_ value: String) -> String { logic.text("M.CUT_WORDS[\(q(value))]") }

    // The list.
    func tripHead(runs: [String]) -> String {
        let items = runs.map { "{run: \(index[$0] ?? -1)}" }.joined(separator: ", ")
        return logic.text("M.tripHead(data, {items: [\(items)]})")
    }
    var howMany: String { logic.text("M.howMany(data)") }
    var incomplete: String { logic.text("M.incomplete(data)") }
    var legend: String { logic.text("M.legend(data)") }
}

/// What `review_page.html` says of a series list.
@MainActor
final class SeriesWords {
    let logic: PageLogic
    private let index: [String: Int]

    init(list: SeriesList) throws {
        let data = String(decoding: try Manifest.canonical(.object(list.stored)), as: UTF8.self)
        logic = try PageLogic(template: PageTemplate.review, page: "review_page.html", data: data,
                              module: "Review")
        index = Dictionary(uniqueKeysWithValues: list.candidates.enumerated().map { (SeriesList.key($1), $0) })
    }

    private func item(_ key: String) -> String { "data.candidates[\(index[key] ?? -1)]" }

    func itemTitle(_ key: String) -> String { logic.text("M.itemTitle(\(item(key)))") }
    func seriesTitle(_ key: String) -> String {
        logic.text("M.seriesTitle(\(item(key)).series, \(item(key)).series_name)")
    }
    func facts(_ key: String) -> [String] { logic.texts("M.facts(\(item(key)))") }
    func flags(_ key: String) -> [String] { logic.texts("M.flags(\(item(key)))") }
    func word(_ value: String) -> String { logic.text("M.WORDS[\(PageLogic.literal(value))]") }
    var values: [String] { logic.texts("M.VALUES") }
    var incomplete: String { logic.text("M.incomplete(data)") }
}
#endif
