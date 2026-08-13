import CoreGraphics

/// Stable geometry for the recorder launcher itself. The launcher's shape and size controls
/// configure the recorded camera bubble, not this settings window: keeping this surface a
/// predictable rectangle leaves enough room for device controls in every selection.
enum LauncherWindowLayout {
    static let contentSize = CGSize(width: 380, height: 520)
    static let cornerRadius: CGFloat = 24
    static let contentHorizontalInset: CGFloat = 16
    static let contentVerticalInset: CGFloat = 14
    static let overlayHorizontalInset: CGFloat = 16
    static let overlayVerticalInset: CGFloat = 24
    static let overlayMaximumWidth: CGFloat = 320
    static let deviceListMaximumHeight: CGFloat = 240
    static let deviceRowHeight: CGFloat = 32
    static let selfViewPanelPadding: CGFloat = 10
    static let controlSpacing: CGFloat = 4
    static let bottomControlSpacing: CGFloat = 8

    static var contentWidth: CGFloat {
        contentSize.width - contentHorizontalInset * 2
    }

    static func equalItemWidth(totalWidth: CGFloat, itemCount: Int, spacing: CGFloat) -> CGFloat {
        guard itemCount > 0 else { return 0 }
        return max(0, (totalWidth - spacing * CGFloat(itemCount - 1)) / CGFloat(itemCount))
    }

    /// The card always leaves a visible, clickable backdrop around itself.
    static func overlayMaximumSize(in window: CGSize) -> CGSize {
        CGSize(width: min(overlayMaximumWidth, max(0, window.width - overlayHorizontalInset * 2)),
               height: max(0, window.height - overlayVerticalInset * 2))
    }

    static func deviceListHeight(itemCount: Int) -> CGFloat {
        min(CGFloat(max(0, itemCount)) * deviceRowHeight, deviceListMaximumHeight)
    }

    /// Migrates frames persisted by older launcher designs while preserving the user's
    /// chosen top-left position. A stale 260/320pt self-view frame must never shrink the
    /// stable settings surface after launch.
    static func frameKeepingTopLeft(saved: CGRect, targetSize: CGSize) -> CGRect {
        CGRect(x: saved.minX,
               y: saved.maxY - targetSize.height,
               width: targetSize.width,
               height: targetSize.height)
    }
}
