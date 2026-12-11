// What the photo library gave, in numbers (R10: a source says what it cannot see). Placed
// in the photo layer's card on the map for now; it takes the model and nothing else, so it
// can sit in another pane as it is.
import SwiftUI
import WanderModel

struct PhotoLibraryStatus: View {
    let photos: PhotoLayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("Access", Self.accessWords(photos.access), id: "photos.status.access")
            if photos.access == .limited {
                note("Only the photos you selected are read. A day with no photo here may have "
                     + "one in the rest of your library.")
            }
            if let s = photos.summary {
                row("Read", s.read.formatted(), id: "photos.status.read")
                row("With a location", s.located.formatted(), id: "photos.status.located")
                row("Added when taken", s.established.formatted(), id: "photos.status.established")
                row("Origin unknown", s.unknown.formatted(), id: "photos.status.unknown")
                row("Days", s.span.map { "\($0.lowerBound) to \($0.upperBound)" } ?? "none",
                    id: "photos.status.range")
                let left = Self.leftOutWords(s.leftOut)
                if !left.isEmpty { row("Not on the map", left, id: "photos.status.leftOut") }
                if !s.knowsArrival {
                    note("This version of iOS does not say when a photo was added, so the origin "
                         + "of every photo is unknown.")
                }
                note("Days are UTC days where a photo's own clock was not read.")
            } else if photos.access.mayRead {
                note("Not read yet.")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("photos.status")
    }

    private func row(_ label: String, _ value: String, id: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(Brand.muted)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(Brand.ink).monospacedDigit()
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier(id)
        }
        .font(.subheadline)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Brand.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func accessWords(_ a: PhotoAccess) -> String {
        switch a {
        case .notDetermined: "Not asked yet"
        case .denied: "Not allowed"
        case .restricted: "Restricted"
        case .limited: "Selected photos only"
        case .full: "All photos"
        }
    }

    static func leftOutWords(_ l: PhotoKitScan.LeftOut) -> String {
        var parts: [String] = []
        if l.screenshots > 0 { parts.append("\(l.screenshots) screenshots") }
        if l.sharedAlbums > 0 { parts.append("\(l.sharedAlbums) from shared albums") }
        if l.undated > 0 { parts.append("\(l.undated) without a date") }
        if l.otherKinds > 0 { parts.append("\(l.otherKinds) other") }
        return parts.joined(separator: ", ")
    }
}
