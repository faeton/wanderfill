// The photo layer's switch on the Explore map: a round button above "Around me" opens a
// card with the switch, what a dot means, the reading's progress and the library's status.
// The card is not a sheet, so it can be open while a region's sheet is.
//
// Access is asked when the owner turns the switch on, after the card has said what is read
// and that nothing leaves the phone; never at launch.
import SwiftUI
import UIKit

/// "Around me" with the photo button above it, for `CornerControl`. The photo button is an
/// overlay, so "Around me" stays exactly where it was.
struct MapCornerButtons: View {
    var body: some View {
        LocateButton()
            .overlay(alignment: .top) {
                PhotoLayerButton().offset(y: -(LocateButton.size + 12))
            }
    }
}

struct PhotoLayerButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let photos = model.photos
        let button = Button { photos.cardShown.toggle() } label: {
            Image(systemName: photos.shown ? "photo.fill" : "photo")
                .font(.title3.weight(.medium))
                .frame(width: LocateButton.size, height: LocateButton.size)
                .contentShape(Circle())
        }
        .foregroundStyle(Brand.river)
        .accessibilityLabel("Photos on the map")
        .accessibilityValue(photos.shown ? "shown" : "hidden")
        .accessibilityIdentifier("photos.layerButton")
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didBecomeActiveNotification)) { _ in photos.refreshAccess() }
        if #available(iOS 26, *) {
            button.glassEffect(.regular.interactive(), in: Circle())
        } else {
            button.background(.regularMaterial, in: Circle())
                .overlay(Circle().stroke(Brand.contour))
        }
    }
}

/// The card, bottom-leading over the map, clear of the corner buttons, the search bar and a
/// region's sheet. `sheetHeight` is measured from the window's bottom, as `CornerControl`
/// takes it.
struct PhotoLayerCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    var sheetHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        if model.photos.cardShown {
            GeometryReader { g in
                let windowBottom = g.size.height + g.safeAreaInsets.bottom
                let bottom = max(12, sheetHeight > 0 ? sheetHeight + 36 - g.safeAreaInsets.bottom : 12)
                // The search bar and its lines above; the buttons' column beside it where the
                // system UI is on top. Where the system takes the trailing side, the buttons
                // are in that column, outside this area.
                let trailing: CGFloat = model.chrome == .top ? 12 + LocateButton.size + 12 : 12
                let top: CGFloat = 64
                let room = max(120, min(windowBottom, g.size.height) - bottom - top)
                let width = min(380, g.size.width - 12 - trailing)
                ScrollView {
                    content
                        .padding(14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            contentHeight = $0
                        }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: width, height: min(room, max(contentHeight, 120)))
                .background(Brand.sheet, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Brand.contour))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 12)
                .padding(.bottom, bottom)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("photos.card")
        }
    }

    private var content: some View {
        let photos = model.photos
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("Photos on the map").font(.headline).foregroundStyle(Brand.ink)
                Spacer(minLength: 8)
                Button { photos.cardShown = false } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Brand.atlas, in: Circle())
                }
                .foregroundStyle(Brand.ink)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("photos.close")
            }
            Toggle(isOn: Binding(get: { photos.shown },
                                 set: { on in Task { await photos.setShown(on) } })) {
                Text("Show where photos were taken").foregroundStyle(Brand.ink)
            }
            .tint(Brand.river)
            .frame(minHeight: 44)
            .disabled(photos.access == .restricted)
            .accessibilityIdentifier("photos.toggle")
            Text("A dot marks where a photo was taken. It is not a visit, and it marks no region.")
                .font(.footnote).foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            legend
            accessNote(photos.access)
            readingLine
            Divider()
            PhotoLibraryStatus(photos: photos)
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(Brand.river).frame(width: 11, height: 11)
                Text("Added when taken: a camera file name, added to the library within a minute.")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().stroke(Brand.muted, lineWidth: 2).frame(width: 11, height: 11)
                Text("Origin unknown: any other photo. Not counted as yours.")
            }
        }
        .font(.footnote).foregroundStyle(Brand.muted)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func accessNote(_ access: PhotoAccess) -> some View {
        switch access {
        case .notDetermined:
            text("Turning this on asks for access to your photos. They are read on this phone: "
                 + "nothing is sent anywhere, nothing is downloaded from iCloud, and nothing is "
                 + "written to your library.")
        case .denied:
            VStack(alignment: .leading, spacing: 4) {
                text("Wanderfill may not read your photos, so there is no photo layer. To allow "
                     + "it: Settings, Privacy & Security, Photos, Wanderfill.")
                settingsButton
            }
        case .restricted:
            text("Photo access is restricted on this device, by Screen Time or a profile.")
        case .limited:
            VStack(alignment: .leading, spacing: 4) {
                text("Only the photos you selected are read.")
                settingsButton
            }
        case .full:
            EmptyView()
        }
    }

    private var settingsButton: some View {
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
        .font(.footnote.bold()).foregroundStyle(Brand.river)
        .frame(minHeight: 44)
        .accessibilityIdentifier("photos.settings")
    }

    @ViewBuilder private var readingLine: some View {
        let photos = model.photos
        switch photos.reading {
        case .reading(let done, let of):
            HStack(spacing: 10) {
                if of > 0 {
                    ProgressView(value: Double(done), total: Double(of)).frame(maxWidth: 80)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(of > 0 ? "Reading \(done.formatted()) of \(of.formatted())" : "Reading…")
                    .font(.footnote).foregroundStyle(Brand.muted)
                    .accessibilityIdentifier("photos.progress")
                Spacer(minLength: 0)
                Button("Cancel") { photos.cancel() }
                    .font(.footnote.bold()).foregroundStyle(Brand.river)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("photos.cancel")
            }
        case .cancelled:
            line(photos.dots == nil ? "Reading cancelled: no photos shown."
                 : "Reading cancelled: the dots are from the last finished reading.",
                 button: "Read again")
        case .failed(let why):
            line("Not read: \(why).", button: "Try again")
        case .done:
            line(photos.summary.map { "Read at \($0.finishedAt.formatted(date: .omitted, time: .shortened))." } ?? "",
                 button: "Read again")
        case .idle:
            EmptyView()
        }
    }

    private func line(_ text: String, button: String) -> some View {
        HStack(spacing: 10) {
            Text(text).font(.footnote).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if model.photos.access.mayRead {
                Button(button) { model.photos.read() }
                    .font(.footnote.bold()).foregroundStyle(Brand.river)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("photos.readAgain")
            }
        }
    }

    private func text(_ s: String) -> some View {
        Text(s).font(.footnote).foregroundStyle(Brand.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
