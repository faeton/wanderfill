// Each detail is one view, placed in a sheet in `compact` and in the detail column in
// `medium` and `wide`. There is no second iPad version of a view (section 11.7).
import SwiftUI

struct PickDetail: View {
    let pick: MapPick

    var body: some View {
        switch pick {
        case .region(let id): RegionDetail(id: id)
        case .object(let object): ObjectDetail(object: object)
        }
    }
}

/// "What is this" for a region. Signed out the tiles carry an id and no name, and a name
/// that cannot be read is said so, never guessed (section 11.2).
struct RegionDetail: View {
    @Environment(AppModel.self) private var model
    let id: Int

    var body: some View {
        DetailBody(kind: "REGION") {
            Text(model.marks?.regionNames[id] ?? "Region \(id)")
                .font(.title2.bold()).foregroundStyle(Brand.ink)
            Text("region \(id)").font(.caption.monospaced()).foregroundStyle(Brand.muted)
            Divider()
            LabeledContent("On your profile") { ProfileStatus(answer: answer) }
            if let m = model.marks, !m.visitedRegions.contains(id) {
                Text("A region whose only visit is a transit is not marked.")
                    .font(.footnote).foregroundStyle(Brand.muted)
            }
        }
    }

    private var answer: ProfileStatus.Answer {
        guard let m = model.marks else { return model.fallback }
        let asOf = m.regionsLive ? "" : " (as of \(m.regionsReadAt.formatted(date: .abbreviated, time: .shortened)))"
        return m.visitedRegions.contains(id) ? .yes("marked visited" + asOf) : .no("not marked" + asOf)
    }
}

/// "What is this" for a series object: what its tile says, and whether the profile has it.
struct ObjectDetail: View {
    @Environment(AppModel.self) private var model
    let object: SeriesObject
    @State private var text: ObjectText?
    @State private var expanded = false

    var body: some View {
        DetailBody(kind: object.seriesName.isEmpty ? "SERIES OBJECT" : object.seriesName.uppercased()) {
            Text(object.name.isEmpty ? "Object \(object.id)" : object.name)
                .font(.title2.bold()).foregroundStyle(Brand.ink)
            if let about = text?.description {
                Text(about)
                    .foregroundStyle(Brand.ink)
                    .lineLimit(expanded ? nil : 6)
                    .onTapGesture { expanded.toggle() }
            } else if !object.description.isEmpty && object.description != object.name {
                Text(object.description).foregroundStyle(Brand.muted)
            }
            if let link = text?.link, let url = URL(string: link), url.scheme?.hasPrefix("http") == true {
                Link(destination: url) {
                    Label(url.host() ?? link, systemImage: "arrow.up.right.square")
                        .font(.callout)
                }
            }
            Divider()
            LabeledContent("On your profile") { ProfileStatus(answer: answer) }
            if let n = object.visitors {
                LabeledContent("Ticked by") {
                    Text("\(n) member\(n == 1 ? "" : "s")").foregroundStyle(Brand.muted)
                }
            }
            Text("Being near an object is not a tick: ticks come from your answers after a "
                 + "trip, never from the map.")
                .font(.footnote).foregroundStyle(Brand.muted)
        }
        .task(id: object.id) {
            expanded = false
            text = await ObjectTexts.text(object.id, series: object.seriesID)
        }
    }

    private var answer: ProfileStatus.Answer {
        guard let m = model.marks, let ticked = m.ticked else { return model.fallback }
        // A series kept from the snapshot says when its list was read (ProfileMarks.asOf).
        let asOf = m.asOf(series: object.seriesID).map {
            " (as of \($0.formatted(date: .abbreviated, time: .shortened)))"
        } ?? ""
        if ticked.contains(object.id) { return .yes("ticked" + asOf) }
        if !m.hasRead(series: object.seriesID) { return .notRead }
        return .no("not ticked" + asOf)
    }
}

struct ProfileStatus: View {
    enum Answer { case signIn, reading, notRead, yes(String), no(String) }
    let answer: Answer

    var body: some View {
        switch answer {
        case .signIn: tag("sign in to see", Brand.unread)
        case .reading: tag("reading…", Brand.unread)
        case .notRead: tag("not read", Brand.unread)
        case .yes(let t): tag(t, Brand.parcel)
        case .no(let t): tag(t, Brand.muted)
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption.monospaced()).foregroundStyle(color)
    }
}

private struct DetailBody<Content: View>: View {
    let kind: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(kind).font(.caption.monospaced()).foregroundStyle(Brand.muted)
                    .padding(.trailing, 48)
                content
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Brand.sheet)
    }
}

struct FromPhotosPane: View {
    #if DEBUG
    @Environment(AppModel.self) private var model

    /// Debug only until every bullet of 11.3 is met: the review cards (ReviewViews.swift).
    var body: some View {
        ReviewPane(review: model.review, layout: model.layout, chrome: model.chrome)
    }
    #else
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
    #endif
}

/// "Sign in" until signed in, then the account's initials. Opens the sign-in sheet or the
/// account (section 11.0). Not a tab.
struct AvatarButton: View {
    @Environment(AppModel.self) private var model

    /// The first letters of the first and the last word: "Ada Lovelace Byron" is "AB".
    nonisolated static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == "-" })
        guard let first = words.first?.first else { return "?" }
        guard words.count > 1, let last = words.last?.first else { return String(first).uppercased() }
        return (String(first) + String(last)).uppercased()
    }

    var body: some View {
        Button { model.avatarTapped() } label: {
            if model.keychainProblem != nil {
                Image(systemName: "exclamationmark.triangle").frame(width: 44, height: 44)
            } else if let account = model.account {
                Text(Self.initials(account.name))
                    .font(.headline).frame(minWidth: 44, minHeight: 44)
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
        VStack(spacing: 10) {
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
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                MarksBanner()
                PlacesOffer()
                AroundMeNote()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        }
    }
}

/// Said once, after the first "around me": what stays on the device and what does not.
/// Location denied: how to allow it.
private struct AroundMeNote: View {
    @Environment(AppModel.self) private var model
    @AppStorage("aroundMeNoteSeen") private var seen = false

    var body: some View {
        if model.location.status == .denied {
            note("Location is off for Wanderfill. To use Around me, allow it in Settings, "
                 + "Privacy & Security, Location Services.") { }
        } else if model.here != nil && !seen {
            note("Your position stays on this phone and is never sent to NomadMania. The map "
                 + "tiles for the area in view are fetched online, so the tile servers see the "
                 + "area and your IP address.") { seen = true }
        }
    }

    private func note(_ text: String, dismiss: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.footnote).foregroundStyle(Brand.ink)
            Button("Got it", action: dismiss).font(.footnote.bold()).foregroundStyle(Brand.river)
                .opacity(model.location.status == .denied ? 0 : 1)
        }
        .padding(12)
        .frame(maxWidth: 320, alignment: .leading)
        .background(Brand.sheet, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.contour))
    }
}

/// "Around me", in the map's bottom-trailing corner (the owner, 2026-12-09). Round and of
/// the system's glass, as the tab bar beside it is on the folded Duo, 48 pt as it is wide.
struct LocateButton: View {
    @Environment(AppModel.self) private var model
    static let size: CGFloat = 48

    var body: some View {
        let button = Button { model.aroundMe() } label: {
            Image(systemName: model.location.status == .allowed ? "location.fill" : "location")
                .font(.title3.weight(.medium))
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .foregroundStyle(Brand.river)
        .accessibilityLabel("Around me")
        if #available(iOS 26, *) {
            button.glassEffect(.regular.interactive(), in: Circle())
        } else {
            button.background(.regularMaterial, in: Circle())
                .overlay(Circle().stroke(Brand.contour))
        }
    }
}

/// A grey line while the profile is read for the map, and when it could not be: then the
/// map shows no visited fill and no ticks, and says why instead of looking empty (R8).
private struct MarksBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let time = { (d: Date) in d.formatted(date: .abbreviated, time: .shortened) }
        switch model.marksReading {
        case .regions:
            if let m = model.marks, !m.regionsLive {
                line("Your profile as of \(time(m.regionsReadAt)); reading it again…", retry: false)
            } else {
                line("Reading your profile…", retry: false)
            }
        case .ticks: line("Reading your series ticks…", retry: false)
        case .failed(let why):
            if let m = model.marks {
                line("Not read now (\(why)). Showing your profile as of \(time(m.regionsReadAt)).",
                     retry: true)
            } else {
                line("Your profile was not read: \(why).", retry: true)
            }
        case .idle: EmptyView()
        }
    }

    private func line(_ text: String, retry: Bool) -> some View {
        HStack(spacing: 10) {
            if !retry { ProgressView().controlSize(.small) }
            Text(text).font(.footnote).foregroundStyle(Brand.muted)
            if retry {
                Button("Try again") { model.loadMarks() }.font(.footnote.bold())
                    .foregroundStyle(Brand.river)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Brand.sheet, in: Capsule())
        .overlay(Capsule().stroke(Brand.contour))
    }
}


/// Below z9 the map groups objects from every object's place. With no file on the device,
/// a line offers to make one from NomadMania's map; nothing is fetched until it is tapped.
private struct PlacesOffer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let a = model.exploreArea
        let zoomedOut = (a.east - a.west) > 1.2
        switch model.places.state {
        case .none where zoomedOut && !model.places.offerDismissed:
            row {
                Text("Groups of objects need every object's place: about 14 MB from "
                     + "NomadMania's map.").font(.footnote).foregroundStyle(Brand.muted)
                Button("Download") { model.places.download() }.font(.footnote.bold())
                    .foregroundStyle(Brand.river)
                Button("Not now") { model.places.offerDismissed = true }.font(.footnote)
                    .foregroundStyle(Brand.muted)
            }
        case .downloading(let done, let of):
            row {
                ProgressView(value: Double(done), total: Double(max(of, 1))).frame(width: 60)
                Text("Object places: \(done) of \(of) map tiles").font(.footnote)
                    .foregroundStyle(Brand.muted)
            }
        case .failed(let why) where zoomedOut:
            row {
                Text("Object places not downloaded: \(why).").font(.footnote)
                    .foregroundStyle(Brand.muted)
                Button("Try again") { model.places.download() }.font(.footnote.bold())
                    .foregroundStyle(Brand.river)
            }
        default: EmptyView()
        }
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10) { content() }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Brand.sheet, in: Capsule())
            .overlay(Capsule().stroke(Brand.contour))
    }
}
