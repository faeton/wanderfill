// The posture harness (Debug, simulator only): `-posture pro|duoFolded|duoUnfolded` shows the
// app's real root inside a window of exactly the measured screen, with the measured safe
// area and size classes, on a simulator with a larger screen (the iPad Pro 13-inch). The
// Duo's inner screen cannot be selected from the command line, so this is how its unfolded
// layout is seen and tested (docs/swift-rebuild.md, section 11.7).
//
// What it is: a second `UIWindow` in the app's own scene, framed at the emulated screen's
// size. Everything in it is the app: its map, its touches, and its sheets and alerts, which
// UIKit presents inside the window that presents them, so they stay inside the frame. The
// safe area is the window's own (`safeAreaInsets` is overridden), the size classes are
// trait overrides. A third window, which takes no touch, draws what the system draws:
// the Duo's 84 pt column on the right, an iPhone's Dynamic Island, the home indicator.
//
// What it is not: the system's own furniture. iOS 27.1 places the Duo's tab bar and a
// navigation bar's trailing items in its side column ("the vertical bar",
// `UITraitCollection.verticalBarEdge`, read-only); an iPad never does, so in the harness
// those bars stay horizontal and take room the Duo gives to the content. Calibrated by
// `PostureUITests` against the native Duo (folded) and iPhone 18 Pro.
#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import UIKit

enum Posture: String, CaseIterable, Sendable {
    case pro, duoFolded, duoUnfolded

    /// The posture asked for at launch, if any.
    static var launch: Posture? {
        UserDefaults.standard.string(forKey: "posture").flatMap(Posture.init(rawValue:))
    }

    /// The screen, in points (measured: section 11.7, and `-measure YES` on the simulators).
    var screen: CGSize {
        switch self {
        case .pro: CGSize(width: 402, height: 874)
        case .duoFolded: CGSize(width: 466, height: 678)
        case .duoUnfolded: CGSize(width: 951, height: 669)
        }
    }
    var insets: UIEdgeInsets {
        switch self {
        case .pro: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        case .duoFolded, .duoUnfolded: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)
        }
    }
    var horizontal: UIUserInterfaceSizeClass { self == .duoUnfolded ? .regular : .compact }
    var vertical: UIUserInterfaceSizeClass { .regular }
    var title: String {
        switch self {
        case .pro: "iPhone 18 Pro"
        case .duoFolded: "Duo folded"
        case .duoUnfolded: "Duo unfolded"
        }
    }
}

/// The emulated screen's window. Its safe area is the posture's, whatever the iPad's is.
final class PostureWindow: UIWindow {
    var posture: Posture = .pro
    override var safeAreaInsets: UIEdgeInsets { posture.insets }
}

/// Hides the iPad's own status bar, which would otherwise add to the emulated top inset.
private final class PostureHostingController: UIHostingController<AnyView> {
    override var prefersStatusBarHidden: Bool { true }
}

/// Draws the system's furniture over the emulated screen; takes no touch.
private final class FurnitureView: UIView {
    var posture: Posture = .pro { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false; isUserInteractionEnabled = false
        accessibilityElementsHidden = true
    }
    required init?(coder: NSCoder) { fatalError("Not archived") }
    override func draw(_ rect: CGRect) {
        let b = bounds, i = posture.insets
        UIColor(white: 0.12, alpha: 1).setFill()
        if i.right > 0 {
            // The Duo's system column: opaque, so anything laid under it shows as wrong.
            UIBezierPath(rect: CGRect(x: b.width - i.right, y: 0, width: i.right, height: b.height)).fill()
            let text = "system\ncolumn" as NSString
            text.draw(in: CGRect(x: b.width - i.right + 6, y: 12, width: i.right - 12, height: 40),
                      withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.white])
        }
        if posture == .pro {
            UIBezierPath(roundedRect: CGRect(x: (b.width - 126) / 2, y: 11, width: 126, height: 37),
                         cornerRadius: 18.5).fill()
        }
        // The home indicator, in the middle of the bottom inset.
        let width: CGFloat = posture == .duoUnfolded ? 180 : 140
        let content = b.width - i.right - i.left
        UIColor(white: 0.12, alpha: 0.8).setFill()
        UIBezierPath(roundedRect: CGRect(x: i.left + (content - width) / 2, y: b.height - 13, width: width, height: 5),
                     cornerRadius: 2.5).fill()
    }
}

/// Holds the two windows and moves them when the posture changes, as a fold does: the
/// same root, the same models, a new size.
@MainActor final class PostureStage: ObservableObject {
    @Published private(set) var posture: Posture
    private var window: PostureWindow?
    private var furniture: UIWindow?
    private var furnitureView: FurnitureView?
    private let root: () -> AnyView

    init(posture: Posture, root: @escaping () -> AnyView) {
        self.posture = posture; self.root = root
    }

    func attach(to scene: UIWindowScene) {
        guard window == nil else { return }
        let window = PostureWindow(windowScene: scene)
        window.posture = posture
        window.rootViewController = PostureHostingController(rootView: root())
        window.accessibilityIdentifier = "posture.screen"
        window.windowLevel = .normal + 1
            let furniture = UIWindow(windowScene: scene)
        let view = FurnitureView(frame: .zero)
        let holder = UIViewController(); holder.view = view
        furniture.rootViewController = holder
        furniture.windowLevel = .alert + 10
        furniture.isUserInteractionEnabled = false
        self.window = window; self.furniture = furniture; furnitureView = view
        apply()
        window.makeKeyAndVisible()
        furniture.isHidden = false
    }

    func set(_ posture: Posture) {
        guard posture != self.posture else { return }
        self.posture = posture
        apply()
    }

    /// The emulated screen's frame on the iPad: top-left, clear of the iPad's own status bar.
    var frame: CGRect { CGRect(origin: CGPoint(x: 24, y: 40), size: posture.screen) }

    private func apply() {
        guard let window, let furniture, let furnitureView else { return }
        window.posture = posture
        window.traitOverrides.horizontalSizeClass = posture.horizontal
        window.traitOverrides.verticalSizeClass = posture.vertical
        // A phone's metrics (list rows, bars, sheets), not the iPad's: the Duo is a phone.
        window.traitOverrides.userInterfaceIdiom = .phone
        window.frame = frame
        furniture.frame = frame
        furnitureView.posture = posture
        window.safeAreaInsetsDidChange()
        window.rootViewController?.view.setNeedsLayout()
        window.rootViewController?.view.layoutIfNeeded()
    }
}

/// The iPad's own window: a plain backdrop, and the buttons that fold and unfold.
struct PostureBackdrop: View {
    @ObservedObject var stage: PostureStage

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(white: 0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                Text("Posture harness · \(stage.posture.title) · \(Int(stage.posture.screen.width)) × \(Int(stage.posture.screen.height)) pt")
                    .font(.headline).accessibilityIdentifier("posture.current")
                    .accessibilityValue(stage.posture.rawValue)
                HStack {
                    ForEach(Posture.allCases, id: \.self) { p in
                        Button(p.title) { stage.set(p) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("posture.\(p.rawValue)")
                    }
                }
            }
            .padding(24)
        }
        .background(SceneReader { stage.attach(to: $0) })
    }
}

/// Owns the stage for the app's life.
struct PostureHost: View {
    @StateObject private var stage: PostureStage
    init(posture: Posture, root: @escaping () -> AnyView) {
        _stage = StateObject(wrappedValue: PostureStage(posture: posture, root: root))
    }
    var body: some View { PostureBackdrop(stage: stage) }
}

private struct SceneReader: UIViewRepresentable {
    let found: (UIWindowScene) -> Void
    func makeUIView(context: Context) -> Probe { Probe(found: found) }
    func updateUIView(_ view: Probe, context: Context) {}
    final class Probe: UIView {
        let found: (UIWindowScene) -> Void
        init(found: @escaping (UIWindowScene) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("Not archived") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else { return }
            DispatchQueue.main.async { [found] in found(scene) }
        }
    }
}
#endif
