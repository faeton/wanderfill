// The review cards on screen (docs/swift-rebuild.md, 11.3), one code path for every window
// (11.7): in `compact` the group list and the card are two screens; in `medium` the list is
// the primary pane and the card the detail; in `wide` the card's photos and its answers split
// again into two columns. Every text on a card is the core's (ReviewWords.swift), except the
// few marked "the app's own" below, which are the owner's to approve.
//
// Nothing here leads: no chip starts selected, none is larger or of another colour, the words
// field starts empty with no placeholder, and no control has the first focus. A chip shows as
// selected only once the owner's press is in the answers file.
#if DEBUG
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WanderModel
import WanderReview

struct ReviewPane: View {
    @Bindable var review: ReviewModel
    let layout: LayoutClass
    let chrome: ChromePlacement

    var body: some View {
        Group {
            if review.groups.isEmpty {
                ReviewEmpty(review: review)
            } else if review.isLong && review.longList == nil {
                LongListNotice(review: review)
            } else {
                switch layout {
                case .compact: compact
                case .medium, .wide: sideBySide
                }
            }
        }
        .background(Brand.atlas)
        .overlay(alignment: .topTrailing) {
            if ProcessInfo.processInfo.environment["WF_REVIEW_AUDIT"] != nil { PhotoAudit(review: review) }
        }
    }

    private var compact: some View {
        NavigationStack(path: Binding(get: { review.selected.map { [$0] } ?? [] },
                                      set: { review.selected = $0.last })) {
            GroupList(review: review, pushes: true)
                .navigationTitle(Tab.fromPhotos.title)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: CardID.self) { card in
                    CardScreen(review: review, card: card, columns: false,
                               backInCorner: chrome == .bottomTrailing)
                        .navigationBarTitleDisplayMode(.inline)
                }
        }
    }

    private var sideBySide: some View {
        HStack(spacing: 0) {
            NavigationStack {
                GroupList(review: review, pushes: false)
                    .navigationTitle(Tab.fromPhotos.title)
                    .navigationBarTitleDisplayMode(.inline)
            }
            .frame(width: detailColumnWidth)
            Divider()
            if let card = review.selected {
                CardScreen(review: review, card: card, columns: layout == .wide, backInCorner: false)
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// UI tests only: what the photo source was asked, read when pressed.
private struct PhotoAudit: View {
    let review: ReviewModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let p = review.photos as? PlaceholderPhotos
            Text(p.map { "outside \($0.outside.count) asked \($0.asked.count) given \($0.given.count)" } ?? "-")
                .font(.caption2).foregroundStyle(Brand.ink)
                .frame(width: 44, height: 44)
                .background(Brand.sheet)
                .accessibilityIdentifier("review.audit")
        }
    }
}

// MARK: the list of groups

private struct GroupList: View {
    @Bindable var review: ReviewModel
    let pushes: Bool

    var body: some View {
        List {
            if let trips = review.trips {
                Section {
                    Text(trips.words.howMany).font(.footnote).foregroundStyle(Brand.muted)
                    if !trips.words.incomplete.isEmpty {
                        Text(trips.words.incomplete).font(.footnote).foregroundStyle(Brand.parcel)
                    }
                }
            }
            if let problem = review.loadProblem {
                Section { NoteLine(text: problem) }
            }
            if let s = review.series, !s.words.incomplete.isEmpty {
                Section { Text(s.words.incomplete).font(.footnote).foregroundStyle(Brand.parcel) }
            }
            if review.longList == .narrower {
                Section { Text(LongListNotice.narrowerHint).font(.footnote).foregroundStyle(Brand.muted) }
            }
            ForEach(review.groups) { group in
                Section {
                    // The group's title as a row, not a section header, so that it grows with
                    // the text size as every other text does.
                    Text(group.title).font(.body.weight(.semibold)).foregroundStyle(Brand.ink)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                        .listRowBackground(Brand.atlas)
                    ForEach(group.cards, id: \.self) { card in row(card) }
                    ForEach(group.also, id: \.self) { line in
                        Text(line).font(.footnote).foregroundStyle(Brand.muted)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Brand.atlas)
        .accessibilityIdentifier("review.groups")
    }

    @ViewBuilder private func row(_ card: CardID) -> some View {
        let label = RowLabel(review: review, card: card)
        if pushes {
            NavigationLink(value: card) { label }
                .accessibilityIdentifier("review.row.\(card.key)")
        } else {
            Button { review.open(card) } label: { label }
                .listRowBackground(review.selected == card ? Brand.river.opacity(0.12) : Brand.sheet)
                .accessibilityIdentifier("review.row.\(card.key)")
                .accessibilityAddTraits(review.selected == card ? .isSelected : [])
        }
    }
}

private struct RowLabel: View {
    let review: ReviewModel
    let card: CardID

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch card {
            case .stay(let id):
                if let w = review.trips?.words {
                    Text(w.regionName(id)).font(.body.weight(.medium)).foregroundStyle(Brand.ink)
                    Text(w.whenText(id)).font(.caption).foregroundStyle(Brand.muted)
                    if let a = review.trips.flatMap({ $0.savedAnswer($0.row(id)) }) {
                        Text(w.answerWord(a)).font(.caption.weight(.semibold)).foregroundStyle(Brand.river)
                    }
                }
            case .cut(let id):
                if let t = review.trips {
                    Text(t.words.edgeQuestion(id)).font(.callout).foregroundStyle(Brand.ink)
                    if let a = t.cutAnswer(id) {
                        Text(t.words.cutWord(a)).font(.caption.weight(.semibold)).foregroundStyle(Brand.river)
                    }
                }
            case .item(let key):
                if let s = review.series {
                    Text(s.words.itemTitle(key)).font(.body.weight(.medium)).foregroundStyle(Brand.ink)
                    if let a = s.saved[key] {
                        Text(s.words.word(a)).font(.caption.weight(.semibold)).foregroundStyle(Brand.river)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: a card, with Previous and Next

private struct CardScreen: View {
    @Bindable var review: ReviewModel
    let card: CardID
    let columns: Bool
    let backInCorner: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    Group {
                        switch card {
                        case .stay(let id): StayCard(review: review, id: id, columns: columns)
                        case .cut(let id): CutCard(review: review, id: id)
                        case .item(let key): ItemCard(review: review, key: key, columns: columns)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(card)
                }
                .onChange(of: card) { scroll.scrollTo(card, anchor: .top) }
            }
            .background(Brand.sheet)
            Divider()
            HStack(spacing: 12) {
                Button { review.step(-1) } label: {
                    Label("Previous", systemImage: "chevron.left").frame(minWidth: 44, minHeight: 44)
                }
                .disabled(!review.canGoBack)
                .accessibilityIdentifier("review.previous")
                Spacer(minLength: 8)
                Button { review.step(1) } label: {
                    HStack { Text("Next"); Image(systemName: "chevron.right") }
                        .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(!review.canGoOn)
                .accessibilityIdentifier("review.next")
                if backInCorner {
                    Button { review.open(nil) } label: {
                        HStack { Image(systemName: "chevron.left"); Text(Tab.fromPhotos.title) }
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("review.back")
                }
            }
            .font(.body.weight(.medium))
            .foregroundStyle(Brand.river)
            .padding(.horizontal, 16)
            .background(Brand.atlas)
        }
    }
}

/// Left and right move between cards, up shows the facts. Only on the card's head, so the
/// photo strip, the text field and VoiceOver keep their own swipes; buttons do the same.
private struct CardSwipes: ViewModifier {
    let review: ReviewModel
    let card: CardID

    func body(content: Content) -> some View {
        content.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 30).onEnded { g in
            let (dx, dy) = (g.translation.width, g.translation.height)
            if abs(dx) > abs(dy) {
                review.step(dx < 0 ? 1 : -1)
            } else if dy < 0, !review.factsShown.contains(card) {
                review.toggleFacts(card)
            }
        })
    }
}

// MARK: a stay

private struct StayCard: View {
    @Bindable var review: ReviewModel
    let id: String
    let columns: Bool

    var body: some View {
        if let deck = review.trips, let q = deck.stays[id] {
            let w = deck.words
            if columns {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) { front(deck, w, q) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 14) { answers(deck, w, q) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    front(deck, w, q)
                    answers(deck, w, q)
                }
            }
        }
    }

    @ViewBuilder private func front(_ deck: TripDeck, _ w: TripWords, _ q: StayQuestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(w.regionName(id)).font(.title2.bold()).foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            Text(w.whenText(id)).font(.subheadline).foregroundStyle(Brand.muted)
            let why = w.whyNot(status: q.status)
            if !why.isEmpty { Text(why).font(.callout.weight(.medium)).foregroundStyle(Brand.ink) }
            ForEach(w.reasons(id), id: \.self) { Text($0).font(.callout).foregroundStyle(Brand.ink) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardSwipes(review: review, card: .stay(id)))
        PhotoStrip(review: review, photos: review.photos.photos(ofStay: q.run))
        FactsSection(review: review, card: .stay(id), title: w.moreAbout,
                     lines: w.facts(id) + w.flags(id))
        let leavable = w.leavable(id), joinable = w.joinable(id)
        ForEach(Array(q.run.flight.enumerated()), id: \.offset) { n, day in
            DayLine(review: review, id: id, text: w.flightText(id, n), day: "\(day)",
                    press: leavable.contains("\(day)") ? (w.leaveDay, "out") : nil)
        }
        ForEach(Array(q.run.jump.enumerated()), id: \.offset) { n, day in
            DayLine(review: review, id: id, text: w.jumpText(id, n), day: "\(day)",
                    press: joinable.contains("\(day)") ? (w.includeDay, "in") : nil)
        }
    }

    @ViewBuilder private func answers(_ deck: TripDeck, _ w: TripWords, _ q: StayQuestion) -> some View {
        let row = deck.row(id)
        let saved = deck.savedAnswer(row)
        let pending = review.pendingAnswer(id)
        Text(w.answerable(id) ? w.askRun : w.askFixed).font(.headline).foregroundStyle(Brand.ink)
        ChipGrid(values: q.takes, label: { w.answerWord($0) }, saved: saved, pending: pending,
                 identifier: "review.chip") { review.press(stay: id, $0) }
        if saved != nil || pending != nil {
            ClearAnswer(identifier: "review.clear") { review.clear(stay: id) }
        }
        ForEach(w.belowMarks, id: \.self) {
            Text($0).font(.footnote).foregroundStyle(Brand.muted).accessibilityIdentifier("review.belowMarks")
        }
        if let note = review.note(.stay(id)) { NoteLine(text: note) }
        WordsBox(review: review, deck: deck, id: id, status: q.status, saved: saved)
    }
}

/// A day beside the stay, said as the page says it, with its one button, unpressed until the
/// owner presses it.
private struct DayLine: View {
    @Bindable var review: ReviewModel
    let id: String
    let text: String
    let day: String
    let press: (label: String, kind: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.callout).foregroundStyle(Brand.ink)
            if let press, let deck = review.trips {
                let on = deck.days(id, press.kind).contains(day)
                Button { review.press(day: day, of: id, kind: press.kind) } label: {
                    HStack {
                        Image(systemName: on ? "checkmark.square.fill" : "square")
                        Text(press.label)
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
                    .background(on ? Brand.river.opacity(0.15) : Brand.sheet, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Brand.river : Brand.contour))
                }
                .foregroundStyle(Brand.ink)
                .accessibilityIdentifier("review.day.\(press.kind).\(day)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.atlas, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct FactsSection: View {
    @Bindable var review: ReviewModel
    let card: CardID
    let title: String
    let lines: [String]

    var body: some View {
        let shown = review.factsShown.contains(card)
        VStack(alignment: .leading, spacing: 6) {
            Button { review.toggleFacts(card) } label: {
                HStack {
                    Image(systemName: shown ? "chevron.down" : "chevron.up")
                    Text(title)
                }
                .frame(minHeight: 44)
            }
            .foregroundStyle(Brand.river)
            .accessibilityIdentifier("review.facts")
            if shown {
                ForEach(lines, id: \.self) {
                    Text($0).font(.footnote).foregroundStyle(Brand.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// The photos of this card and no others, each with its origin as the core names it.
private struct PhotoStrip: View {
    let review: ReviewModel
    let photos: [CardPhoto]
    /// Grows with the text size, so the origin badge is never cut.
    @ScaledMetric(relativeTo: .caption2) private var side: CGFloat = 96

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(photos) { photo in
                    // The origin under the photo, not over it: it grows with the text size and
                    // is never cut by the photo's frame.
                    VStack(alignment: .leading, spacing: 4) {
                        Group {
                            if let image = review.photos.thumbnail(photo.id, side: side) {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else {
                                Brand.contour
                            }
                        }
                        .frame(width: side, height: side)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                        Text(photo.origin)
                            .font(.caption).foregroundStyle(Brand.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: side, alignment: .leading)
                            .accessibilityIdentifier("review.photo")
                    }
                }
            }
        }
        .accessibilityIdentifier("review.photos")
    }
}

/// The words: an empty field, its label, and nothing typed for the owner.
private struct WordsBox: View {
    @Bindable var review: ReviewModel
    let deck: TripDeck
    let id: String
    let status: String
    let saved: String?

    var body: some View {
        let w = deck.words
        let draft = review.draft(id)
        VStack(alignment: .leading, spacing: 8) {
            Text(ReviewWords.wordsLabel).font(.headline).foregroundStyle(Brand.ink)
            if status == "held" {
                Text(w.wordsLabel(id)).font(.footnote).foregroundStyle(Brand.muted)
            }
            PlainTextView(text: Binding(get: { review.draft(id) }, set: { review.drafts[id] = $0 }),
                          label: ReviewWords.wordsLabel)
                .frame(minHeight: 88)
                .background(Brand.sheet, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Brand.contour))
            if !draft.isEmpty, let problem = deck.wordsProblem(draft) {
                NoteLine(text: "These words cannot be taken: " + problem + ".")
            }
            let canSave = Trips.says(JSONString(draft))
                && (status == "held" || saved != nil || review.pendingAnswer(id) != nil)
            Button { review.saveWords(stay: id) } label: {
                Text(ReviewWords.saveWords).frame(minWidth: 44, minHeight: 44).padding(.horizontal, 12)
            }
            .disabled(!canSave)
            .foregroundStyle(Brand.river)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Brand.contour))
            .accessibilityIdentifier("review.saveWords")
            let said = deck.said(id)
            if !said.isEmpty {
                Text(ReviewWords.keptReplies(said.count)).font(.caption).foregroundStyle(Brand.muted)
                    .accessibilityIdentifier("review.said")
            }
        }
    }
}

/// UITextView with every suggestion off and no placeholder: what the owner types, and nothing
/// else, ever appears in it (11.3, Words).
struct PlainTextView: UIViewRepresentable {
    @Binding var text: String
    let label: String

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.font = UIFont.preferredFont(forTextStyle: .body)
        v.adjustsFontForContentSizeCategory = true
        v.backgroundColor = .clear
        v.autocorrectionType = .no
        v.autocapitalizationType = .none
        v.spellCheckingType = .no
        v.smartQuotesType = .no
        v.smartDashesType = .no
        v.smartInsertDeleteType = .no
        v.inlinePredictionType = .no
        if #available(iOS 18.0, *) {
            v.writingToolsBehavior = .none
            v.mathExpressionCompletionType = .no
        }
        v.textContentType = nil
        v.dataDetectorTypes = []
        v.isScrollEnabled = false
        v.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        v.accessibilityLabel = label
        v.accessibilityIdentifier = "review.words"
        v.delegate = context.coordinator
        v.text = text
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        if v.text != text { v.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(88, fit.height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textViewDidChange(_ v: UITextView) { text.wrappedValue = v.text }
    }
}

// MARK: a place between two stays

private struct CutCard: View {
    @Bindable var review: ReviewModel
    let id: String

    var body: some View {
        if let deck = review.trips {
            let w = deck.words
            VStack(alignment: .leading, spacing: 14) {
                Text(w.edgeQuestion(id)).font(.title3.weight(.semibold)).foregroundStyle(Brand.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(CardSwipes(review: review, card: .cut(id)))
                ForEach(w.edgeNotes(id), id: \.self) { Text($0).font(.callout).foregroundStyle(Brand.ink) }
                let standing = w.standing(id)
                if !standing.isEmpty {
                    Text(standing).font(.callout).foregroundStyle(Brand.muted)
                        .accessibilityIdentifier("review.standing")
                }
                ChipGrid(values: ["same", "cut"], label: { w.cutWord($0) }, saved: deck.cutAnswer(id),
                         pending: nil, identifier: "review.cut", maxColumns: 2) { review.press(cut: id, $0) }
                if deck.cutAnswer(id) != nil {
                    ClearAnswer(identifier: "review.clear") { review.clear(cut: id) }
                }
                if let note = review.note(.cut(id)) { NoteLine(text: note) }
            }
        }
    }
}

// MARK: a series item

private struct ItemCard: View {
    @Bindable var review: ReviewModel
    let key: String
    let columns: Bool

    var body: some View {
        if let deck = review.series, let c = deck.items[key] {
            let w = deck.words
            let front = VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(w.itemTitle(key)).font(.title2.bold()).foregroundStyle(Brand.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(w.seriesTitle(key)).font(.subheadline).foregroundStyle(Brand.muted)
                    ForEach(w.flags(key), id: \.self) { Text($0).font(.callout).foregroundStyle(Brand.ink) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(CardSwipes(review: review, card: .item(key)))
                PhotoStrip(review: review, photos: review.photos.photos(ofItem: c))
                ForEach(w.facts(key), id: \.self) { Text($0).font(.footnote).foregroundStyle(Brand.ink) }
            }
            let answers = VStack(alignment: .leading, spacing: 14) {
                ChipGrid(values: w.values, label: { w.word($0) }, saved: deck.saved[key], pending: nil,
                         identifier: "review.say", maxColumns: 3) { review.press(item: key, $0) }
                if deck.saved[key] != nil {
                    ClearAnswer(identifier: "review.clear") { review.clear(item: key) }
                }
                if let note = review.note(.item(key)) { NoteLine(text: note) }
            }
            if columns {
                HStack(alignment: .top, spacing: 24) {
                    front.frame(maxWidth: .infinity, alignment: .leading)
                    answers.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 14) { front; answers }
            }
        }
    }
}

// MARK: the chips

/// Equal chips in a fixed order, none selected until the owner's press is saved, all of one
/// size and colour, wrapping onto rows and never into a horizontal scroller.
struct ChipGrid: View {
    let values: [String]
    let label: (String) -> String
    let saved: String?
    let pending: String?
    let identifier: String
    var maxColumns = 4
    let press: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        EqualGrid(columns: typeSize.isAccessibilitySize ? min(2, maxColumns) : maxColumns, spacing: 8) {
            ForEach(values, id: \.self) { value in
                let on = saved == value
                let waiting = pending == value && !on
                Button { press(value) } label: {
                    Text(label(value))
                        // Footnote, so that "travelguru" and "remember" fit a quarter of a
                        // phone's width whole, not broken by a hyphen.
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(on ? Color.white : Brand.ink)
                        .background(on ? Brand.river : Brand.sheet, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(
                            waiting || on ? Brand.river : Brand.contour,
                            style: StrokeStyle(lineWidth: waiting ? 2 : 1, dash: waiting ? [5, 3] : [])))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(identifier).\(value)")
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityValue(waiting ? ReviewWords.notSavedYet : "")
            }
        }
    }
}

/// "Clear this answer", as on the pages, shown only where there is an answer to clear. A
/// text button, apart from the chips, so it is never taken for one of the answers.
private struct ClearAnswer: View {
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(ReviewModel.clearWord).font(.footnote).underline()
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Brand.river)
        .accessibilityIdentifier(identifier)
    }
}

/// A grid whose cells all have the size of the largest, in rows of `columns`.
struct EqualGrid: Layout {
    let columns: Int
    let spacing: CGFloat

    private func cell(_ width: CGFloat, _ subviews: Subviews) -> CGSize {
        let cols = max(1, min(columns, subviews.count))
        let w = max(44, (width - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        let h = subviews.map { $0.sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 44
        return CGSize(width: w, height: max(44, h))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340
        let c = cell(width, subviews)
        let cols = max(1, min(columns, subviews.count))
        let rows = (subviews.count + cols - 1) / cols
        return CGSize(width: width, height: CGFloat(rows) * c.height + CGFloat(max(0, rows - 1)) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let c = cell(bounds.width, subviews)
        let cols = max(1, min(columns, subviews.count))
        for (n, view) in subviews.enumerated() {
            let (row, col) = (n / cols, n % cols)
            view.place(at: CGPoint(x: bounds.minX + CGFloat(col) * (c.width + spacing),
                                   y: bounds.minY + CGFloat(row) * (c.height + spacing)),
                       proposal: ProposedViewSize(c))
        }
    }
}

private struct NoteLine: View {
    let text: String
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Brand.parcel)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("review.note")
    }
}

// MARK: no list, and a long one

private struct ReviewEmpty: View {
    @Bindable var review: ReviewModel
    @State private var importing = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle").font(.largeTitle).foregroundStyle(Brand.river)
            Text(Tab.fromPhotos.title).font(.title2.bold())
            Text(ReviewWords.emptyDebug).multilineTextAlignment(.center).foregroundStyle(Brand.muted)
            if let problem = review.loadProblem { NoteLine(text: problem) }
            Button(ReviewWords.openList) { importing = true }
                .frame(minHeight: 44)
                .foregroundStyle(Brand.river)
                .accessibilityIdentifier("review.openList")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) { review.load(file: [UInt8](data), name: url.lastPathComponent) }
            }
        }
    }
}

/// Over about twenty questions: how many, and three ways on, none chosen for the owner.
struct LongListNotice: View {
    @Bindable var review: ReviewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(Self.title(review.queue.count)).font(.title2.bold()).foregroundStyle(Brand.ink)
                    .accessibilityIdentifier("review.longList")
                Text(Self.body).foregroundStyle(Brand.ink)
                ChipGrid(values: LongListChoice.allCases.map(\.rawValue), label: { Self.label($0) },
                         saved: nil, pending: nil, identifier: "review.long", maxColumns: 1) {
                    review.longList = LongListChoice(rawValue: $0)
                }
            }
            .padding(24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // The app's own words: for the owner to approve.
    static func title(_ n: Int) -> String { "\(n) questions" }
    static let body = "That is a long list to answer. You can make a narrower one, with a shorter "
        + "window of days; answer this one over several sittings, for every answer is kept as you "
        + "give it; or carry on now."
    static func label(_ value: String) -> String {
        switch LongListChoice(rawValue: value) {
        case .narrower: "A narrower window"
        case .sittings: "Several sittings"
        case .carryOn: "Carry on"
        case nil: value
        }
    }
    static let narrowerHint = "A narrower list is made where this one was made (trips review or "
        + "series review with other --since and --until), and opened here in its place."
}

/// The few words on a card that are not the core's. Each is a question for the owner.
enum ReviewWords {
    /// Section 11.3's own words for the field.
    static let wordsLabel = "Anything you want to say about it?"
    static let saveWords = "Save these words"
    static let notSavedYet = "pressed, not saved until there are words"
    static func keptReplies(_ n: Int) -> String { n == 1 ? "1 reply kept with this answer" : "\(n) replies kept with this answer" }
    static let emptyDebug = "Debug: open a trips or series list file made by the command line. "
        + "Answers are written to this app's Documents, and nothing is sent anywhere."
    static let openList = "Open a list file"
}
#endif
