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

/// "Sign in" until signed in, then the account's initial. Opens the sign-in sheet or the
/// account (section 11.0). Not a tab.
struct AvatarButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.avatarTapped() } label: {
            if model.keychainProblem != nil {
                Image(systemName: "exclamationmark.triangle").frame(width: 44, height: 44)
            } else if let account = model.account {
                Text(String(account.name.first ?? "?").uppercased())
                    .font(.headline).frame(width: 44, height: 44)
            } else {
                Text("Sign in").font(.headline).padding(.horizontal, 16).frame(height: 44)
            }
        }
        .foregroundStyle(Brand.ink)
        .background(Brand.sheet, in: Capsule())
        .overlay(Capsule().stroke(Brand.contour))
        .accessibilityLabel(model.account.map { "Account, \($0.name)" }
                            ?? (model.keychainProblem != nil ? "Account, Keychain error" : "Sign in"))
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
            if showsAvatar { AvatarButton() }
        }
        .padding(.horizontal, 12)
    }
}
