// The review cards' model (section 11.3): moving never changes an answer, a press writes what
// the core's writer writes for the same reply, a change of mind keeps every earlier reply, and
// a held stay's quality waits for words. The lists are made up (ReviewLists/make-lists.py).
import XCTest
import WanderModel
import WanderReview
@testable import Wanderfill

private let lists = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("ReviewLists")
private func bytes(_ name: String) throws -> [UInt8] {
    [UInt8](try Data(contentsOf: lists.appendingPathComponent(name)))
}

private let A = "901:2031-05-01:2031-05-05"   // offered, a flight day at each end
private let B = "902:2031-05-06:2031-05-07"   // offered, a day beside a jump it may include
private let C = "903:2031-05-09:2031-05-09"   // held, brief: "1" answers it by itself
private let D = "904:2031-05-16:2031-05-17"   // held, may not be over: needs words
private let AB = "\(A)|\(B)", BC = "\(B)|\(C)", CD = "\(C)|\(D)"

@MainActor
final class ReviewModelTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func model(series: Bool = false) throws -> ReviewModel {
        let m = ReviewModel(photos: PlaceholderPhotos(), directory: dir)
        m.load(tripList: try bytes("trips.json"), name: "trips.json")
        if series { m.load(seriesList: try bytes("series.json"), name: "series.json") }
        XCTAssertNil(m.loadProblem)
        return m
    }

    private func answersFile(_ m: ReviewModel) -> Data? { FileManager.default.contents(atPath: m.trips!.path) }

    // MARK: the cards are the core's questions, in the list's order

    func testCardsAreTheQuestionsOfTheListInItsOrder() throws {
        let m = try model(series: true)
        XCTAssertEqual(m.groups.count, 3)  // two stretches of trips (D may not be over), one series
        XCTAssertEqual(m.groups[0].cards, [.stay(A), .cut(AB), .stay(B), .cut(BC), .stay(C)])
        XCTAssertEqual(m.groups[1].cards, [.cut(CD), .stay(D)])
        // The series items in the order `questions` asks them.
        guard case .object(let q) = SeriesAsk.questions(m.series!.list),
              case .array(let s)? = q["series"], case .object(let first)? = s.first,
              case .array(let items)? = first["items"] else { return XCTFail("no questions") }
        let asked = items.compactMap { v -> CardID? in
            if case .object(let o) = v, case .string(let id)? = o["id"] { return .item(Py.text(id)) } else { return nil }
        }
        XCTAssertEqual(m.groups[2].cards, asked)
        XCTAssertEqual(Set(asked), Set(["922:1", "922:2", "922:3", "922:4"].map { CardID.item($0) }))
        XCTAssertNil(m.selected, "no card is opened for the owner")
        XCTAssertFalse(m.isLong)
    }

    func testEveryLabelIsThePagesOwnWords() throws {
        let m = try model(series: true)
        let w = m.trips!.words
        XCTAssertEqual(m.trips!.stays[A]!.takes, ["1", "2", "3", "4", "5", "6", "no", "?"])
        XCTAssertEqual(m.trips!.stays[A]!.takes.map(w.answerWord), [
            "1 – transit", "2 – minimal visit", "3 – good visit", "4 – worked here", "5 – lived here",
            "6 – travelguru", "Not a visit – leave it out", "I don't remember",
        ])
        XCTAssertEqual(w.leaveDay, "Leave this day out")
        XCTAssertEqual(w.includeDay, "Include this day")
        XCTAssertEqual(w.cutWord("same"), "Same trip")
        XCTAssertEqual(w.cutWord("cut"), "A new trip starts here")
        XCTAssertEqual(w.askRun, "Was this a visit? Press one answer.")
        XCTAssertEqual(w.belowMarks, ["\"1 – transit\": stored, but does not mark the region on NomadMania."])
        XCTAssertEqual(w.leavable(A), ["2031-05-01", "2031-05-05"])
        XCTAssertEqual(w.joinable(B), ["2031-05-08"])
        XCTAssertTrue(w.flightText(A, 1).hasPrefix("The last day is a flight day: 2031-05-05"), w.flightText(A, 1))
        XCTAssertTrue(w.jumpText(B, 0).hasSuffix("unless you include it."), w.jumpText(B, 0))
        XCTAssertEqual(w.reasons(D), ["This stretch may not be over: no photo on a later day shows you in another region."])
        XCTAssertTrue(w.wordsLabel(C).hasPrefix("Answer \"1 – transit\" and nothing more is needed."))
        XCTAssertTrue(w.standing(BC).contains("Same trip"), w.standing(BC))
        // After a stay that may not be over, trips.py cuts until it has words: its note says
        // so, and no line says "one trip" or "Same trip".
        XCTAssertEqual(w.standing(CD), "")
        XCTAssertNil(w.logic.lastFailure)
        let s = m.series!.words
        XCTAssertEqual(s.values, ["y", "n", "q"])
        XCTAssertEqual(s.values.map(s.word), ["I was there", "I was not there", "I don't remember"])
        XCTAssertEqual(s.flags("922:2").first, "Conflict: a photo that day has an impossible jump")
    }

    // MARK: moving changes nothing

    func testEveryTransitionLeavesTheAnswersUntouched() throws {
        let m = try model(series: true)
        m.press(stay: A, "3")
        m.press(cut: AB, "cut")
        m.press(item: "922:1", "q")
        let before = answersFile(m)
        let series = FileManager.default.contents(atPath: m.series!.path)
        for card in m.queue {
            m.open(card)
            m.toggleFacts(card)
            m.step(1); m.step(-1); m.step(1)
            m.toggleFacts(card)
        }
        m.open(nil)
        m.step(1)
        m.drafts[D] = "typed, never saved"  // a draft is not an answer
        m.step(1)
        XCTAssertEqual(answersFile(m), before)
        XCTAssertEqual(FileManager.default.contents(atPath: m.series!.path), series)
        XCTAssertEqual(m.trips!.savedAnswer(m.trips!.row(B)), nil, "an unanswered card stays unanswered")
        XCTAssertEqual(m.trips!.cutAnswer(BC), nil)
    }

    // MARK: a press is the core's writer, byte for byte

    func testAPressWritesWhatTheCoresWriterWritesForTheSameReply() throws {
        let m = try model()
        m.press(stay: A, "3")
        let core = dir.appendingPathComponent("core.json").path
        _ = try TripAsk.record(path: core, list: m.trips!.list, said: .string(JSONString("3 – good visit")),
                               runs: [(A, JSONObject([("a", .string(JSONString("3")))]))], cuts: [])
        XCTAssertEqual(answersFile(m), FileManager.default.contents(atPath: core))
    }

    /// Python's `trip_ask.record` for the same two replies (made with the package, as
    /// make-lists.py makes the list): the file is the CLI's, to the byte.
    func testAChangeOfMindIsAReplaceAndKeepsEveryEarlierReply() throws {
        let m = try model()
        m.press(stay: A, "3")
        m.press(stay: A, "4")
        let python = "{\n \"format\": 1,\n \"account\": 1,\n \"manifest\": \"b66e603ce59c6c5c11b5dbeca2e01984d24c7817ce28bc0810e249a98c719a3e\",\n \"runs\": {\n  \"901:2031-05-01:2031-05-05\": {\n   \"a\": \"4\"\n  }\n },\n \"cuts\": {},\n \"said\": [\n  {\n   \"text\": \"3 – good visit\",\n   \"runs\": [\n    \"901:2031-05-01:2031-05-05\"\n   ]\n  },\n  {\n   \"text\": \"4 – worked here\",\n   \"runs\": [\n    \"901:2031-05-01:2031-05-05\"\n   ]\n  }\n ]\n}"
        XCTAssertEqual(String(decoding: answersFile(m)!, as: UTF8.self), python)
        XCTAssertEqual(m.trips!.said(A), ["3 – good visit", "4 – worked here"])
        m.press(cut: AB, "same")
        m.press(cut: AB, "cut")
        XCTAssertEqual(m.trips!.cutAnswer(AB), "cut")
        XCTAssertEqual(m.trips!.said(AB), ["Same trip", "A new trip starts here"])
    }

    // MARK: a held stay waits for words

    func testAHeldStayWithoutWordsSavesNothing() throws {
        let m = try model()
        m.press(stay: D, "3")
        XCTAssertNil(answersFile(m), "a held stay's quality is not saved without words")
        XCTAssertEqual(m.pendingAnswer(D), "3")
        m.drafts[D] = "   "
        m.saveWords(stay: D)
        XCTAssertNil(answersFile(m), "blank is no words")
        m.drafts[D] = "we stayed two nights by the harbour"
        m.saveWords(stay: D)
        XCTAssertEqual(m.trips!.row(D), JSONObject([("a", .string(JSONString("3"))),
                                                     ("words", .string(JSONString("we stayed two nights by the harbour")))]))
        XCTAssertEqual(m.trips!.said(D), ["3 – good visit\nwe stayed two nights by the harbour"])
        XCTAssertNil(m.pendingAnswer(D))
        XCTAssertEqual(m.trips!.missing(D), [])
    }

    /// After a relaunch the box holds the words the file holds, and another quality is
    /// saved with them, as the page does, without writing them into `said` again.
    func testSavedWordsAreInTheBoxAfterARelaunch() throws {
        let m = try model()
        m.press(stay: D, "3")
        m.drafts[D] = "we stayed two nights by the harbour"
        m.saveWords(stay: D)
        let again = ReviewModel(photos: PlaceholderPhotos(), directory: dir)
        again.load(tripList: try bytes("trips.json"), name: "trips.json")
        XCTAssertEqual(again.draft(D), "we stayed two nights by the harbour")
        again.press(stay: D, "4")
        XCTAssertNil(again.pendingAnswer(D))
        XCTAssertEqual(again.trips!.savedAnswer(again.trips!.row(D)), "4")
        XCTAssertEqual(again.trips!.said(D).last, "4 – worked here")
    }

    /// The same press twice keeps one reply: the file already says it.
    func testTheSamePressAgainWritesNothing() throws {
        let m = try model(series: true)
        m.press(stay: A, "3")
        m.press(cut: AB, "cut")
        m.press(item: "922:1", "y")
        let trips = answersFile(m)
        let series = FileManager.default.contents(atPath: m.series!.path)
        m.press(stay: A, "3")
        m.press(cut: AB, "cut")
        m.press(item: "922:1", "y")
        XCTAssertEqual(answersFile(m), trips)
        XCTAssertEqual(FileManager.default.contents(atPath: m.series!.path), series)
    }

    func testOneOnABriefStayAndNoOrDontRememberNeedNoWords() throws {
        let m = try model()
        m.press(stay: C, "2")
        XCTAssertNil(answersFile(m))
        m.press(stay: C, "1")
        XCTAssertEqual(m.trips!.savedAnswer(m.trips!.row(C)), "1")
        XCTAssertNil(m.pendingAnswer(C))
        m.press(stay: D, "?")
        XCTAssertEqual(m.trips!.savedAnswer(m.trips!.row(D)), "?")
    }

    func testWordsThatCannotBeTakenAreRefusedInTheCoresWords() throws {
        let m = try model()
        m.press(stay: D, "3")
        m.drafts[D] = "line one\nline two"
        m.saveWords(stay: D)
        XCTAssertNil(answersFile(m))
        XCTAssertEqual(m.note(.stay(D)), "they have a line break or another control character in them")
    }

    // MARK: the days beside a stay

    func testADayIsLeftOutByAPressAndTakenBackByAnother() throws {
        let m = try model()
        m.press(stay: A, "3")
        m.press(day: "2031-05-01", of: A, kind: "out")
        XCTAssertEqual(m.trips!.days(A, "out"), ["2031-05-01"])
        m.press(day: "2031-05-01", of: A, kind: "out")
        XCTAssertEqual(m.trips!.days(A, "out"), [], "the last day too")
        XCTAssertEqual(m.trips!.row(A), JSONObject([("a", .string(JSONString("3")))]))
        XCTAssertNil(m.note(.stay(A)))
        m.press(day: "2031-05-01", of: A, kind: "out")
        m.press(day: "2031-05-05", of: A, kind: "out")
        XCTAssertEqual(m.trips!.days(A, "out"), ["2031-05-01", "2031-05-05"])
        m.press(day: "2031-05-01", of: A, kind: "out")
        XCTAssertEqual(m.trips!.days(A, "out"), ["2031-05-05"])
        XCTAssertEqual(m.trips!.said(A).last, "Leave this day out: 2031-05-01 (pressed again)")
        m.press(day: "2031-05-08", of: B, kind: "in")
        XCTAssertEqual(m.trips!.days(B, "in"), ["2031-05-08"])
        XCTAssertNil(m.trips!.savedAnswer(m.trips!.row(B)), "a day pressed is no quality")
    }

    // MARK: a list that cannot be opened

    func testAListThatCannotBeOpenedIsSaidAndTheOtherStays() throws {
        let m = try model(series: true)
        m.load(seriesList: Array("{}".utf8), name: "bad.json")
        XCTAssertNotNil(m.series, "the series opened before stays")
        XCTAssertTrue(m.loadProblem?.hasPrefix("bad.json: ") ?? false, m.loadProblem ?? "")
        m.load(tripList: try bytes("trips.json"), name: "trips.json")
        XCTAssertNotNil(m.loadProblem, "a good trip list does not hide the series' problem")
        m.load(seriesList: try bytes("series.json"), name: "series.json")
        XCTAssertNil(m.loadProblem)
    }

    // MARK: clearing, as the pages' "Clear this answer"

    func testClearThisAnswerTakesTheAnswerAndKeepsEveryReply() throws {
        let m = try model(series: true)
        m.press(stay: A, "3")
        m.press(cut: AB, "cut")
        m.press(item: "922:1", "y")
        m.clear(stay: A)
        m.clear(cut: AB)
        m.clear(item: "922:1")
        XCTAssertNil(m.trips!.savedAnswer(m.trips!.row(A)))
        XCTAssertNil(m.trips!.cutAnswer(AB))
        XCTAssertNil(m.series!.saved["922:1"])
        XCTAssertEqual(m.trips!.said(A), ["3 – good visit", ReviewModel.clearWord])
        XCTAssertEqual(m.series!.said["922:1"], ["I was there", ReviewModel.clearWord])
        XCTAssertNil(m.note(.stay(A)))
        // The same as the core's writer, cleared the same way.
        let core = dir.appendingPathComponent("core.json").path
        let list = m.trips!.list
        _ = try TripAsk.record(path: core, list: list, said: .string(JSONString("3 – good visit")),
                               runs: [(A, JSONObject([("a", .string(JSONString("3")))]))], cuts: [])
        _ = try TripAsk.record(path: core, list: list, said: .string(JSONString("A new trip starts here")),
                               runs: [], cuts: [(AB, .string(JSONString("cut")))])
        _ = try TripAsk.record(path: core, list: list, said: .string(JSONString(ReviewModel.clearWord)),
                               runs: [(A, JSONObject([("a", .null)]))], cuts: [], replace: true)
        _ = try TripAsk.record(path: core, list: list, said: .string(JSONString(ReviewModel.clearWord)),
                               runs: [], cuts: [(AB, .null)], replace: true)
        XCTAssertEqual(answersFile(m), FileManager.default.contents(atPath: core))
    }

    func testAHeldStaysUnsavedQualityIsClearedWithNothingWritten() throws {
        let m = try model()
        m.press(stay: D, "3")
        XCTAssertEqual(m.pendingAnswer(D), "3")
        m.clear(stay: D)
        XCTAssertNil(m.pendingAnswer(D))
        XCTAssertNil(answersFile(m))
    }

    // MARK: series

    func testASeriesPressIsTheCoresWriterAndAChangeKeepsTheReply() throws {
        let m = try model(series: true)
        m.press(item: "922:1", "y")
        m.press(item: "922:1", "n")
        let deck = m.series!
        XCTAssertEqual(deck.saved, ["922:1": "n"])
        XCTAssertEqual(deck.said["922:1"], ["I was there", "I was not there"])
        let core = dir.appendingPathComponent("core-series.json").path
        _ = try SeriesAsk.record(path: core, list: deck.list, said: .string(JSONString("I was there")),
                                 items: [("922:1", .string(JSONString("y")))])
        _ = try SeriesAsk.record(path: core, list: deck.list, said: .string(JSONString("I was not there")),
                                 items: [("922:1", .string(JSONString("n")))], replace: true)
        XCTAssertEqual(FileManager.default.contents(atPath: deck.path), FileManager.default.contents(atPath: core))
    }

    // MARK: a long list, and the photos

    func testALongListIsSaidAndNothingIsChosen() throws {
        let m = ReviewModel(photos: PlaceholderPhotos(), directory: dir)
        m.load(tripList: try bytes("trips-long.json"), name: "trips-long.json")
        XCTAssertEqual(m.queue.count, 43)
        XCTAssertTrue(m.isLong)
        XCTAssertNil(m.longList)
    }

    func testThePhotoSourceCountsAThumbnailOutsideTheCardsOwnSet() throws {
        let m = try model()
        let photos = m.photos as! PlaceholderPhotos
        let own = photos.photos(ofStay: m.trips!.stays[A]!.run)
        XCTAssertEqual(own.count, 6)
        _ = photos.thumbnail(own[0].id, side: 10)
        XCTAssertEqual(photos.outside, [])
        _ = photos.thumbnail("stay/\(B)/0", side: 10)
        XCTAssertEqual(photos.outside, ["stay/\(B)/0"])
    }
}
