// The layout of every screen comes from the width the root view is given, never from the
// device (docs/swift-rebuild.md, section 11.7). The thresholds live here and nowhere else.
import SwiftUI

enum LayoutClass: String, Sendable {
    /// One pane, detail in a bottom sheet, a tab bar.
    case compact
    /// Two panes: the primary view and a trailing detail column; tabs as a top bar.
    case medium
    /// Sidebar, primary view and detail column.
    case wide

    /// Set from the measured windows (section 11.7). Placeholders until the Duo is measured.
    static let mediumMinWidth: CGFloat = 500
    static let wideMinWidth: CGFloat = 900

    init(width: CGFloat) {
        self = width >= Self.wideMinWidth ? .wide
            : width >= Self.mediumMinWidth ? .medium : .compact
    }
}

/// Where Back, Close and Done sit. `bottomTrailing` where system UI takes a side of the
/// screen rather than its top: chosen from the safe area, never from the device's name.
enum ChromePlacement: String, Sendable {
    case top
    case bottomTrailing

    init(insets: EdgeInsets) {
        let side = max(insets.leading, insets.trailing)
        self = side > insets.top ? .bottomTrailing : .top
    }
}

/// The width of the detail column in `medium` and `wide`.
let detailColumnWidth: CGFloat = 360
