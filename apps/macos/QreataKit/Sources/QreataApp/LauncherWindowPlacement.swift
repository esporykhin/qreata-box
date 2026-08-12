import CoreGraphics

/// Pure geometry for deciding where the standalone launcher window (`LauncherWindowController`)
/// should reopen — split out from that AppKit controller specifically so this decision has a
/// unit-testable seam (`NSScreen`/`NSPanel` can't be constructed in a test target the way
/// `CGRect` math can).
///
/// Root problem this guards against: the controller persists the panel's frame to
/// `UserDefaults` on every move/resize. If the screen arrangement changes afterward — an
/// external display gets disconnected, a resolution changes, screens get rearranged — the
/// saved rect can end up entirely off every currently-connected screen. Restoring it as-is
/// would reopen the window somewhere the user can never see or reach it again, with no way
/// back short of deleting the preference by hand.
enum LauncherWindowPlacement {
    /// Minimum on-screen overlap (in points) a saved rect must have with some screen before
    /// it's trusted at all — small enough that a window mostly on-screen with just a sliver
    /// hanging off an edge still restores where the user left it (then gets clamped fully
    /// on-screen below), large enough that a rect which is essentially entirely off-screen
    /// (leftover from a since-disconnected display, say) doesn't count as "reachable".
    private static let minimumOverlapWidth: CGFloat = 80
    private static let minimumOverlapHeight: CGFloat = 40

    /// Resolves the rect the launcher window should actually open at.
    ///
    /// - `saved == nil` (nothing persisted yet, e.g. first launch): `defaultFor`.
    /// - `saved` doesn't meaningfully overlap ANY rect in `screens`: `defaultFor` — trusting
    ///   it would strand the window off-screen.
    /// - `saved` overlaps a screen by at least `minimumOverlapWidth`×`minimumOverlapHeight`:
    ///   that saved rect, clamped fully inside that screen's visible frame (unchanged if it
    ///   was already fully inside; shifted back on-screen if only partially hanging off an
    ///   edge).
    static func resolve(saved: CGRect?, screens: [CGRect], defaultFor: CGRect) -> CGRect {
        guard let saved else { return defaultFor }
        guard let screen = bestScreen(for: saved, in: screens) else { return defaultFor }
        return clamp(saved, to: screen)
    }

    /// The first screen `rect` overlaps by at least the minimum threshold, or `nil` if none
    /// qualifies. First-match (not "most overlap") is enough here — screens don't overlap
    /// each other, so at most one candidate would ever qualify in practice.
    private static func bestScreen(for rect: CGRect, in screens: [CGRect]) -> CGRect? {
        screens.first { screen in
            let overlap = rect.intersection(screen)
            return !overlap.isNull
                && overlap.width >= minimumOverlapWidth
                && overlap.height >= minimumOverlapHeight
        }
    }

    /// Shifts `rect` so it sits fully inside `screen`, preserving `rect`'s size on an axis
    /// where it already fits — but when `rect` is itself larger than `screen` along an axis
    /// (a saved frame from a taller/wider screen that no longer applies, e.g. a stale
    /// pre-redesign frame from before the panel shrank), that axis's size is clamped DOWN to
    /// the screen's size and pinned to that screen's origin on that axis, so the resolved
    /// rect is always fully containable — never just "pinned but still overhanging".
    private static func clamp(_ rect: CGRect, to screen: CGRect) -> CGRect {
        var size = rect.size
        size.width = min(size.width, screen.width)
        size.height = min(size.height, screen.height)

        var origin = rect.origin

        if rect.width >= screen.width {
            origin.x = screen.minX
        } else {
            origin.x = min(max(rect.minX, screen.minX), screen.maxX - size.width)
        }

        if rect.height >= screen.height {
            origin.y = screen.minY
        } else {
            origin.y = min(max(rect.minY, screen.minY), screen.maxY - size.height)
        }

        return CGRect(origin: origin, size: size)
    }
}
