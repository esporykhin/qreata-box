import CoreGraphics

/// Where and how large the editor window opens.
///
/// The editor used to open at a fixed 1100×720 regardless of the screen. On a 1440×900
/// desktop that leaves the layout (900×600 minimum + a 320pt side panel + toolbar +
/// transport bar + timeline) with barely any room, so panels ended up clipped. Instead the
/// window now fills the screen's visible frame minus a margin, capped at `idealMaximum` so
/// it doesn't sprawl absurdly on a 6K display, and never shrinks below the layout's own
/// minimum even on a small screen (the window is resizable — a too-small screen produces a
/// window whose content scrolls, not one that silently clips).
///
/// Pure geometry so it can be unit-tested without a screen; `EditorWindowManager` feeds it
/// `NSScreen.visibleFrame`.
enum EditorWindowGeometry {
    /// Layout minimum declared by `EditorWindowView` (`.frame(minWidth: 900, minHeight: 600)`).
    static let minimumSize = CGSize(width: 900, height: 600)
    /// Beyond this an editor window is just wasted whitespace on very large displays.
    static let idealMaximum = CGSize(width: 1680, height: 1050)
    /// Breathing room left around the window inside the visible frame.
    static let margin: CGFloat = 24

    /// Content rect for a new editor window, centered inside `visibleFrame`.
    static func contentRect(forVisibleFrame visibleFrame: CGRect) -> CGRect {
        let available = CGSize(width: max(visibleFrame.width - margin * 2, 0),
                               height: max(visibleFrame.height - margin * 2, 0))
        let size = CGSize(width: max(min(available.width, idealMaximum.width), minimumSize.width),
                          height: max(min(available.height, idealMaximum.height), minimumSize.height))
        let origin = CGPoint(x: visibleFrame.midX - size.width / 2,
                             y: visibleFrame.midY - size.height / 2)
        return CGRect(origin: origin, size: size)
    }
}
