// Each detail is one view, placed in a sheet in `compact` and in the detail column in
// `medium` and `wide`. There is no second iPad version of a view (section 11.7).
import SwiftUI

/// "What is this" for a region. Signed out the tiles carry an id and no name, and a name
/// that cannot be read is said so, never guessed (section 11.2).
struct RegionDetail: View {
    let region: RegionPick

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("REGION").font(.caption.monospaced()).foregroundStyle(Brand.muted)
            Text("Region \(region.id)").font(.title2.bold()).foregroundStyle(Brand.ink)
            Text("Sign in to see its name.").foregroundStyle(Brand.muted)
            Divider()
            LabeledContent("On your profile") {
                Text("sign in to see").font(.caption.monospaced()).foregroundStyle(Brand.unread)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Brand.sheet)
    }
}

struct FromPhotosPane: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle").font(.largeTitle).foregroundStyle(Brand.river)
            Text("From photos").font(.title2.bold())
            Text("Trips and series from the photos on this device come in a later version. "
                 + "Nothing is read or written yet.")
                .multilineTextAlignment(.center).foregroundStyle(Brand.muted)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.atlas)
    }
}

struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("An unofficial client for NomadMania. It writes to your public, ranked "
                     + "profile, and only after you approve a plan. NomadMania may suspend "
                     + "accounts at its discretion; that risk is yours.")
                Text("Signing in comes in the next build.").foregroundStyle(Brand.muted)
                Spacer()
            }
            .padding(20)
            .navigationTitle("Sign in")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

/// The search field and the avatar over the map, inside the safe area on every edge.
struct MapChrome: View {
    @Environment(AppModel.self) private var model
    var showsAvatar = true

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Brand.muted)
                Text("Region, country, place").foregroundStyle(Brand.unread)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 44)
            .background(Brand.sheet, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Brand.contour))
            if showsAvatar {
                Button("Sign in") { model.signInShown = true }
                    .font(.headline).foregroundStyle(Brand.ink)
                    .padding(.horizontal, 16).frame(height: 44)
                    .background(Brand.sheet, in: Capsule())
                    .overlay(Capsule().stroke(Brand.contour))
            }
        }
        .padding(.horizontal, 12)
    }
}
