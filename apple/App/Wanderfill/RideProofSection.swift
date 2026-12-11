#if DEBUG
import PhotosUI
import SwiftUI

/// A stop's proof photos in its detail: for each of its places, the pictures attached from
/// the library with the facts their files carry, and the owner's own tick that the place's
/// notes were followed. A local checklist, never a claim: it sets no Done, and Done needs
/// none of it. Pictures come through the system picker (no library permission, nothing
/// written to the library); there is no camera in the app, so every picture keeps the
/// Camera's own provenance for the review that later makes the claim.
struct RideProofSection: View {
    @ObservedObject var model: RideModel
    let stop: RideStop
    @ObservedObject private var store: RideProofStore

    init(model: RideModel, stop: RideStop) {
        self.model = model; self.stop = stop
        store = RideProofStore.shared(for: model.directory)
    }

    var body: some View {
        let places = stop.places.filter { !$0.isReference }
        ForEach(places) { place in
            RideProofPlace(store: store, place: place, titled: places.count > 1, last: place.id == places.last?.id)
        }
        .onAppear { store.adoptOldTicks(for: places) }
    }
}

/// One place's pictures, its tick and its state.
private struct RideProofPlace: View {
    @ObservedObject var store: RideProofStore
    let place: RidePlace
    let titled: Bool
    let last: Bool
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        let proof = store.proof(place.id)
        Section {
            ForEach(proof.photos) { photo in
                RideProofRow(store: store, place: place, photo: photo)
            }
            if let error = store.error, last {
                Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Brand.parcel)
                    .accessibilityIdentifier("ride.proof.error")
                    .onTapGesture { store.error = nil }
            }
            if store.attaching.contains(place.id) {
                HStack {
                    ProgressView()
                    Text(store.reading[place.id].map { "Reading \($0.number) of \($0.total)" } ?? "Reading the pictures…")
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("ride.proof.reading")
            }
            PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images,
                         preferredItemEncoding: .current, photoLibrary: .shared()) {
                Label(proof.photos.isEmpty ? "Attach photos" : "Attach more photos", systemImage: "photo.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("ride.proof.attach.\(place.id)")
            #if targetEnvironment(simulator)
            RideProofTestFeed(store: store, place: place)
            #endif
            Toggle(isOn: Binding(get: { store.proof(place.id).ticked(notes: place.notes) },
                                 set: { store.setConditions($0, for: place) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("I did what the notes ask")
                    Text("Your own tick, against the imported notes for \(titled ? place.displayName : "this place") below.")
                        .font(.caption).foregroundStyle(.secondary)
                    if proof.tickedOtherNotes(notes: place.notes) {
                        Text("The notes changed since you ticked them" + (proof.conditionsAt.map {
                            " (\($0.formatted(date: .abbreviated, time: .shortened)))" } ?? "") + ".")
                            .font(.caption).foregroundStyle(Brand.parcel)
                            .accessibilityIdentifier("ride.proof.notesChanged.\(place.id)")
                    }
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("ride.proof.conditions.\(place.id)")
            state(proof)
        } header: {
            Text(titled ? "Proof photos · \(place.displayName)" : "Proof photos")
        } footer: {
            if last {
                Text("Kept on this phone only. This does not mark a NomadMania visit: the claim is made later, from your photos, in a review.")
                    .accessibilityIdentifier("ride.proof.footer")
            }
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await load(items) }
        }
    }

    @ViewBuilder private func state(_ proof: RidePlaceProof) -> some View {
        switch proof.status(notes: place.notes) {
        case .ready:
            Label("Proof ready · on this phone only", systemImage: "checkmark.seal.fill")
                .foregroundStyle(Brand.river).font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("ride.proof.ready.\(place.id)")
        case .partial:
            Text(proof.photos.isEmpty ? "Notes ticked · no photo yet"
                 : proof.tickedOtherNotes(notes: place.notes) ? "Photo attached · notes changed, not ticked"
                 : "Photo attached · notes not ticked yet")
                .font(.subheadline).foregroundStyle(Brand.muted)
                .accessibilityIdentifier("ride.proof.partial.\(place.id)")
        case .none:
            EmptyView()
        }
    }

    /// One picture at a time: the store loads the next only after the last is thumbnailed.
    private func load(_ items: [PhotosPickerItem]) async {
        await store.attach(items.map(\.itemIdentifier), to: place.id) { index in
            try? await items[index].loadTransferable(type: Data.self)
        }
    }
}

/// One attached picture: its thumbnail, its facts and Remove.
struct RideProofRow: View {
    @ObservedObject var store: RideProofStore
    let place: RidePlace
    let photo: RideProofPhoto
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let facts = photo.facts(pin: place.coordinate)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) { thumbnail(facts); Spacer(minLength: 8); remove }
                    text(facts)
                }
            } else {
                HStack(alignment: .top, spacing: 12) { thumbnail(facts); text(facts); remove }
            }
        }
        .padding(.vertical, 2)
        .confirmationDialog("Remove this photo from the stop?",
                            isPresented: Binding(get: { store.removal == RideProofRemoval(placeID: place.id, photoID: photo.id) },
                                                 set: { if !$0, store.removal?.photoID == photo.id { store.removal = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) { store.remove(photoID: photo.id, from: place.id) }
            Button("Cancel", role: .cancel) { store.removal = nil }
        } message: {
            Text("It stays in your photo library; only its copy on this stop goes.")
        }
    }

    private func thumbnail(_ facts: String) -> some View {
        let side: CGFloat = typeSize.isAccessibilitySize ? 120 : 72
        return Group {
            if let image = UIImage(contentsOfFile: store.thumbnailURL(photo).path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").font(.title2).foregroundStyle(Brand.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Brand.atlas)
            }
        }
        .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel("Photo. \(facts)")
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("ride.proof.photo")
    }
    private func text(_ facts: String) -> some View {
        Text(facts).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
    }
    private var remove: some View {
        Button(role: .destructive) { store.removal = RideProofRemoval(placeID: place.id, photoID: photo.id) } label: {
            Image(systemName: "trash").frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Remove photo")
        .accessibilityIdentifier("ride.proof.remove")
    }
}

#if targetEnvironment(simulator)
/// UI tests only: attaches the pictures in `RIDE_PROOF_FEED` (base64, one per line) as the
/// picker would hand them over. Simulator, Debug, and only with `-rideProofFeed`.
private struct RideProofTestFeed: View {
    @ObservedObject var store: RideProofStore
    let place: RidePlace
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-rideProofFeed"),
           let feed = ProcessInfo.processInfo.environment["RIDE_PROOF_FEED"] {
            Button("Attach test pictures") {
                let pictures = feed.split(separator: "\n").enumerated().compactMap { index, line -> (data: Data, assetID: String?)? in
                    Data(base64Encoded: String(line)).map { ($0, "feed:\(index)") }
                }
                Task { await store.attach(pictures, to: place.id) }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("ride.proof.feed.\(place.id)")
        }
    }
}
#endif
#endif
