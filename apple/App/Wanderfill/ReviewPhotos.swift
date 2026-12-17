// The photos a review card shows: those of the stay, or of the item, and no others (rule 7:
// photos of other days, other regions or the gap around a stay are not shown). The real
// source comes with the phone's photo source (section 9.3); until then a source that draws
// placeholders stands in, and it keeps every request, so a test can show that nothing outside
// the card's own set was asked for.
#if DEBUG
import SwiftUI
import UIKit
import WanderModel
import WanderReview

/// One photo of a card, with the origin the source can tell (section 9.1).
struct CardPhoto: Identifiable, Hashable, Sendable {
    let id: String
    /// The origin's name as the core spells it (`own-camera`, `glasses`, `unknown`, ...).
    let origin: String
}

/// What a card asks of the photo source. A stay is asked by its region and its own moments,
/// an item by its key; a thumbnail only by an id that one of those answers gave.
@MainActor
protocol ReviewPhotoSource: AnyObject {
    func photos(ofStay run: ListedRun) -> [CardPhoto]
    func photos(ofItem candidate: SeriesCandidate) -> [CardPhoto]
    func thumbnail(_ id: String, side: CGFloat) -> UIImage?
}

/// Placeholders, as many as the list says the stay has: no library is read. Every request is
/// kept, and a thumbnail of an id that no answer gave is counted as `outside`.
@MainActor
final class PlaceholderPhotos: ReviewPhotoSource {
    private(set) var given: Set<String> = []
    private(set) var asked: [String] = []
    private(set) var outside: [String] = []

    func photos(ofStay run: ListedRun) -> [CardPhoto] {
        // Shown on the card at most a dozen; the count is the list's, not this.
        let out = (0..<min(run.photos, 12)).map {
            CardPhoto(id: "stay/\(run.id)/\($0)", origin: run.glasses > $0 ? "glasses" : "own-camera")
        }
        given.formUnion(out.map(\.id))
        return out
    }

    func photos(ofItem c: SeriesCandidate) -> [CardPhoto] {
        let out = (0..<min(c.photos, 12)).map {
            CardPhoto(id: "item/\(SeriesList.key(c))/\($0)", origin: c.origins[$0 % max(c.origins.count, 1)])
        }
        given.formUnion(out.map(\.id))
        return out
    }

    func thumbnail(_ id: String, side: CGFloat) -> UIImage? {
        asked.append(id)
        if !given.contains(id) { outside.append(id) }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let hue = CGFloat(id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        return renderer.image { ctx in
            UIColor(hue: hue, saturation: 0.25, brightness: 0.85, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }
}
#endif
