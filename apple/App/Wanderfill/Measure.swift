// Launch argument `-measure YES`: what the window is given, shown on screen and appended to
// Documents/measure.jsonl on every change, so the Duo can be measured in both postures
// (section 11.7). Sizes, insets, size classes and the hinge only: no location, no photo.
import SwiftUI
import UIKit

enum Measure {
    static let enabled = UserDefaults.standard.bool(forKey: "measure")

    @MainActor static func log(_ row: [String: Any]) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              var line = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
        else { return }
        line.append(0x0A)
        let url = docs.appendingPathComponent("measure.jsonl")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: url)
        }
    }
}

struct MeasureOverlay: View {
    @Environment(AppModel.self) private var model
    let size: CGSize
    let insets: EdgeInsets
    let layout: LayoutClass
    let chrome: ChromePlacement
    @Environment(\.horizontalSizeClass) private var h
    @Environment(\.verticalSizeClass) private var v
    @State private var hinge = "not reported"

    private var row: [String: Any] {
        var screen: [String: Any] = [:]
        if let s = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            let b = s.screen.bounds
            screen = ["w": b.width, "h": b.height, "scale": s.screen.scale,
                      "orientation": s.interfaceOrientation.rawValue]
        }
        return [
            "time": ISO8601DateFormatter().string(from: Date()),
            "width": size.width, "height": size.height,
            "insets": ["top": insets.top, "leading": insets.leading,
                       "bottom": insets.bottom, "trailing": insets.trailing],
            "hSizeClass": h == .regular ? "regular" : "compact",
            "vSizeClass": v == .regular ? "regular" : "compact",
            "layout": layout.rawValue, "chrome": chrome.rawValue,
            "hinge": hinge, "screen": screen, "region": model.region?.id ?? -1,
        ]
    }

    var body: some View {
        let text = String(format: "%.0f×%.0f pt  insets t%.0f l%.0f b%.0f r%.0f\n",
                          size.width, size.height, insets.top, insets.leading,
                          insets.bottom, insets.trailing)
            + "size class h:\(h == .regular ? "R" : "C") v:\(v == .regular ? "R" : "C")  "
            + "\(layout.rawValue) / \(chrome.rawValue)\nhinge: \(hinge)"
            + "  region: \(model.region.map { String($0.id) } ?? "none")"
        Text(text)
            .font(.caption2.monospaced())
            .padding(8)
            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
            // On the right: on the Duo that half stays sharp while it folds.
            .padding(.trailing, max(insets.trailing, 8))
            .padding(.top, max(insets.top, 8) + 120)
            .allowsHitTesting(false)
            .background(HingeReader { hinge = $0 })
            .onAppear { Measure.log(row) }
            .onChange(of: text) { Measure.log(row) }
    }
}

/// UIKit's hinge (iOS 27.1+): its status and angle, if the device reports one. UIKit says
/// nothing about where the fold is on the screen.
private struct HingeReader: UIViewRepresentable {
    let update: (String) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        if #available(iOS 27.1, *) {
            let interaction = UIHingeInteraction { _, change in
                guard let h = change.hinge else { update("none"); return }
                let status = switch h.status {
                case .closed: "closed"
                case .partiallyOpen: "partially open"
                case .fullyOpen: "fully open"
                default: "unknown"
                }
                // `angle` is in radians: about π fully open, about 0 closed (measured).
                update(String(format: "%@ %.0f°", status, h.angle * 180 / .pi))
            }
            view.addInteraction(interaction)
        } else {
            DispatchQueue.main.async { update("no API before iOS 27.1") }
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
