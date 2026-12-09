// One root for every window: the layout class decides where each pane goes, and the model
// keeps the selection when the class changes (section 11.7).
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        GeometryReader { geo in
            let layout = LayoutClass(width: geo.size.width)
            let chrome = ChromePlacement(insets: geo.safeAreaInsets)
            Group {
                switch layout {
                case .compact: CompactRoot(chrome: chrome)
                case .medium: MediumRoot()
                case .wide: WideRoot()
                }
            }
            .overlay(alignment: .topTrailing) {
                if Measure.enabled {
                    MeasureOverlay(size: geo.size, insets: geo.safeAreaInsets,
                                   layout: layout, chrome: chrome)
                }
            }
        }
        .sheet(isPresented: $model.signInShown) { SignInSheet() }
        .sheet(isPresented: $model.accountShown) { AccountSheet() }
        .task {
            model.loadAccount()
            #if DEBUG
            // `-show signIn|account`: opens a sheet at launch, for screenshots.
            switch UserDefaults.standard.string(forKey: "show") {
            case "signIn", "signInWeb", "signInPaste": model.signInShown = true
            case "account": model.accountShown = true
            default: break
            }
            // `-aroundMe YES`: presses Around me at launch, for screenshots.
            if UserDefaults.standard.bool(forKey: "aroundMe") { model.aroundMe() }
            #endif
        }
    }
}

// MARK: compact: one pane, detail in a sheet, a tab bar

private struct CompactRoot: View {
    @Environment(AppModel.self) private var model
    let chrome: ChromePlacement
    /// A new region opens the sheet low, with the name and the status, and the map above
    /// it; dragging the grabber up gives half, then all of the height for the details.
    static let peek = PresentationDetent.height(180)
    @State private var sheetDetent: PresentationDetent = peek

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            ZStack(alignment: .top) {
                ExploreMap(coveredBottom: model.pick == nil ? 0 : model.sheetHeight)
                    .ignoresSafeArea()
                MapChrome().padding(.top, 8)
            }
            // One sheet that stays up while the pick changes: `sheet(item:)` dismissed and
            // presented it again on every new region, and it came back nearly full height.
            .sheet(isPresented: Binding(get: { model.pick != nil },
                                        set: { if !$0 { model.pick = nil } })) {
                DetailSheet(chrome: chrome) {
                    if let pick = model.pick { PickDetail(pick: pick) }
                }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        model.sheetHeight = $0
                    }
                    .presentationDetents([Self.peek, .medium, .large], selection: $sheetDetent)
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
            .tabItem { Label(Tab.map.title, systemImage: Tab.map.symbol) }
            .tag(Tab.map)

            FromPhotosPane()
                .tabItem { Label(Tab.fromPhotos.title, systemImage: Tab.fromPhotos.symbol) }
                .tag(Tab.fromPhotos)
        }
        .tint(Brand.parcel)
        .onChange(of: model.pick) { sheetDetent = Self.peek }
    }
}

/// A sheet's grabber, its Close and the swipe down. Close sits top-trailing, or in the
/// bottom-trailing cluster where system UI takes a side (`ChromePlacement`).
private struct DetailSheet<Content: View>: View {
    @Environment(AppModel.self) private var model
    let chrome: ChromePlacement
    @ViewBuilder let content: Content

    var body: some View {
        content
            .overlay(alignment: chrome == .top ? .topTrailing : .bottomTrailing) {
                Button { model.pick = nil } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Brand.atlas, in: Circle())
                }
                .foregroundStyle(Brand.ink)
                .accessibilityLabel("Close")
                .padding(12)
            }
            .presentationDragIndicator(.visible)
    }
}

// MARK: medium: tabs as a top bar, the primary view and a detail column

private struct MediumRoot: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack {
                Picker("Section", selection: $model.tab) {
                    ForEach(Tab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).frame(maxWidth: 280)
                Spacer()
                AvatarButton()
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Brand.sheet)
            Divider()
            PrimaryAndDetail()
        }
        .tint(Brand.river)
    }
}

/// The map never sits under a sheet here: the detail column takes width from it.
private struct PrimaryAndDetail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            switch model.tab {
            case .map:
                ZStack(alignment: .top) {
                    // The map alone runs under the system UI; its controls stay inside.
                    ExploreMap()
                        .ignoresSafeArea(edges: model.pick == nil ? [.bottom, .trailing]
                                                                    : [.bottom])
                    MapChrome(showsAvatar: false).frame(maxWidth: 480).padding(.top, 8)
                }
                if let pick = model.pick {
                    Divider()
                    PickDetail(pick: pick)
                        .overlay(alignment: .topTrailing) {
                            Button { model.pick = nil } label: {
                                Image(systemName: "xmark").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Close")
                        }
                        .frame(width: detailColumnWidth)
                        .background(Brand.sheet.ignoresSafeArea())
                }
            case .fromPhotos:
                FromPhotosPane()
            }
        }
    }
}

// MARK: wide: sidebar, primary view and detail column

private struct WideRoot: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(Tab.allCases, selection: Binding(get: { model.tab },
                                                  set: { if let t = $0 { model.tab = t } })) {
                Label($0.title, systemImage: $0.symbol).tag($0)
            }
            .navigationTitle("Wanderfill")
            .safeAreaInset(edge: .bottom) {
                AvatarButton().padding()
            }
        } detail: {
            PrimaryAndDetail()
        }
        .tint(Brand.river)
    }
}

/// The one map, as the Explore view: the model's pick, marks and "around me".
struct ExploreMap: View {
    @Environment(AppModel.self) private var model
    var coveredBottom: CGFloat = 0

    var body: some View {
        @Bindable var model = model
        MapPane(area: $model.exploreArea, pick: $model.pick, marks: model.marks.marks,
                flyRequest: model.flyRequest, here: model.here,
                showsUser: model.location.status == .allowed, coveredBottom: coveredBottom)
    }
}
