// One root for every window: the layout class decides where each pane goes, and the model
// keeps the selection when the class changes (section 11.7).
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    #if DEBUG
    @AppStorage("lastTab") private var lastTab = ""
    @State private var restoredTab = false
    #endif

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
            .onChange(of: chrome, initial: true) { model.chrome = chrome }
            .onChange(of: layout, initial: true) { model.layout = layout }
            .overlay(alignment: .topTrailing) {
                if Measure.enabled {
                    MeasureOverlay(size: geo.size, insets: geo.safeAreaInsets,
                                   layout: layout, chrome: chrome)
                }
            }
        }
        .sheet(isPresented: $model.signInShown) { SignInSheet() }
        .sheet(isPresented: $model.accountShown) { AccountSheet() }
        #if DEBUG
        .onChange(of: model.tab) { _, tab in lastTab = tab.rawValue }
        #endif
        .task {
            #if DEBUG
            if !restoredTab {
                restoredTab = true
                if ProcessInfo.processInfo.arguments.contains("-ride") {
                    model.tab = .trips
                } else if let tab = Tab(rawValue: lastTab) {
                    model.tab = tab
                } else if UserDefaults.standard.bool(forKey: "rideShown") {
                    model.tab = .trips
                }
            }
            #endif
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
            if UserDefaults.standard.bool(forKey: "downloadPlaces") { model.places.download() }
            // `-pickRegion ID`: opens a region's sheet at launch, for screenshots.
            let r = UserDefaults.standard.integer(forKey: "pickRegion")
            if r > 0 { model.pick = .region(r) }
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
            .overlay {
                CornerControl(sheetHeight: model.pick == nil ? 0 : model.sheetHeight,
                              aboveTabs: true) { MapCornerButtons() }
            }
            .overlay { PhotoLayerCard(sheetHeight: model.pick == nil ? 0 : model.sheetHeight) }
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
            #if DEBUG
            TripsPane()
                .tabItem { Label(Tab.trips.title, systemImage: Tab.trips.symbol) }
                .tag(Tab.trips)
            #endif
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
            .overlay(alignment: .topTrailing) {
                if chrome == .top { close.padding(12) }
            }
            // Where the system takes a side (the folded Duo), Close goes in that side's
            // empty lower part, not over the text (the owner, 2026-12-09).
            .overlay { if chrome != .top { CornerControl { close } } }
            .presentationDragIndicator(.visible)
    }

    private var close: some View {
        Button { model.pick = nil } label: {
            Image(systemName: "xmark").font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(Brand.atlas, in: Circle())
        }
        .foregroundStyle(Brand.ink)
        .accessibilityLabel("Close")
    }
}

/// One 44 pt control in the bottom-trailing corner. Where system UI takes the trailing side
/// (the folded Duo: a column 84 pt wide with the clock at its top), the control goes in that
/// column's empty lower part; elsewhere inside the safe area. `sheetHeight`, measured from
/// the window's bottom, keeps it above a sheet.
struct CornerControl<Control: View>: View {
    @Environment(AppModel.self) private var model
    var sheetHeight: CGFloat = 0
    /// The tab bar is in the same side column on the folded Duo, at its bottom.
    var aboveTabs = false
    @ViewBuilder let control: Control

    /// Leave one row per tab in the folded Duo's side column.
    static var columnTabBar: CGFloat { CGFloat(Tab.allCases.count) * 60 + 20 }
    /// Its centre's distance from the window's trailing edge, measured on the device.
    static var columnTabBarCentre: CGFloat { 48 }

    var body: some View {
        GeometryReader { g in
            control.position(point(g))
        }
    }

    private func point(_ g: GeometryProxy) -> CGPoint {
        let inset = g.safeAreaInsets
        let half: CGFloat = 24, gap: CGFloat = 12
        var p: CGPoint
        if model.chrome == .bottomTrailing && inset.trailing >= 2 * half + 8 {
            let floor = aboveTabs ? Self.columnTabBar + gap : max(34, gap)
            // Centred on the tab bar's pill, which sits 48 pt from the window's edge rather
            // than at the column's middle (the owner's Duo, 2026-12-09).
            let x = aboveTabs ? g.size.width + inset.trailing - Self.columnTabBarCentre
                              : g.size.width + inset.trailing / 2
            p = CGPoint(x: x, y: g.size.height + inset.bottom - floor - half)
        } else {
            p = CGPoint(x: g.size.width - gap - half, y: g.size.height - gap - half)
        }
        if sheetHeight > 0 {
            let windowBottom = g.size.height + inset.bottom
            // The sheet's own top edge and grabber sit above its measured content.
            p.y = min(p.y, windowBottom - sheetHeight - 24 - gap - half)
        }
        return p
    }
}

// MARK: medium: tabs as a top bar, the primary view and a detail column

private struct MediumRoot: View {
    @Environment(AppModel.self) private var model

    /// The system's tab bar, as in `compact`: the system puts it where the window has room
    /// (the owner, 2026-12-09, liked it in the folded Duo's side column better than a
    /// segmented control along the top).
    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            PrimaryAndDetail()
                .tabItem { Label(Tab.map.title, systemImage: Tab.map.symbol) }
                .tag(Tab.map)
            PrimaryAndDetail()
                .tabItem { Label(Tab.fromPhotos.title, systemImage: Tab.fromPhotos.symbol) }
                .tag(Tab.fromPhotos)
            #if DEBUG
            TripsPane()
                .tabItem { Label(Tab.trips.title, systemImage: Tab.trips.symbol) }
                .tag(Tab.trips)
            #endif
        }
        .tint(Brand.parcel)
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
                        .overlay { CornerControl(aboveTabs: true) { MapCornerButtons() } }
                        .overlay { PhotoLayerCard() }
                    MapChrome().frame(maxWidth: 520).padding(.top, 8)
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
            #if DEBUG
            case .trips:
                TripsPane()
            #endif
            }
        }
    }
}

#if DEBUG
private struct TripsPane: View {
    @EnvironmentObject private var ride: RideModel
    var body: some View { RideView(model: ride) }
}
#endif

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
        let _ = model.places.version  // a new file regroups the map
        MapPane(area: $model.exploreArea, pick: $model.pick, marks: model.marks,
                flyRequest: model.flyRequest, here: model.here,
                showsUser: model.location.status == .allowed, coveredBottom: coveredBottom,
                photoDots: model.photos.mapDots)
    }
}
