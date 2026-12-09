// The site's "Atlas" tokens (site/assets/site.css), light and dark. To become one asset
// catalog shared with the Mac app; colours only for now, the typefaces come later.
import SwiftUI
import UIKit

enum Brand {
    static let ink = dynamic(0x1B231F, 0xE6ECE7)
    static let atlas = dynamic(0xEEF1EC, 0x121815)
    static let sheet = dynamic(0xF8FAF7, 0x1A221E)
    static let parcel = dynamic(0xD46233, 0xE57B4C)
    static let river = dynamic(0x2B6F73, 0x6FB3B5)
    static let contour = dynamic(0xBAC5BE, 0x34403A)
    static let unread = dynamic(0x8A958F, 0x6E7A74)
    static let muted = dynamic(0x56625C, 0xA3AFA8)

    /// A colour for the map's style. MapLibre takes no dynamic colour and the base map is
    /// light in both modes, so the light value is used: in dark mode `sheet` drew every
    /// unticked object nearly black (the owner's Duo, 2026-12-09).
    static func onMap(_ color: Color) -> UIColor {
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
    }

    /// The visited regions on the map: a pale yellow, the owner's choice (2026-12-09) over
    /// the parcel orange, which read as "not yet submitted".
    static let visitedFill = UIColor(red: 0xF4 / 255, green: 0xD3 / 255, blue: 0x5E / 255, alpha: 1)

    /// Hex for a map style expression, which takes no dynamic colour.
    static func hex(_ color: Color, dark: Bool) -> String {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(
            userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }

    private static func rgb(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
