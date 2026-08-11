import CoreGraphics

/// Pure geometry for the recorded-cursor overlay's arrow shape — shared by the export
/// compositor (`RenderEngine.RenderLoopLive`, which turns this into a `CGImage` via
/// `CGContext`) and the editor's live preview (`QreataApp.PreviewPlayerView`, which draws
/// it straight into a SwiftUI `Canvas`/`Path`) so the two never visibly disagree about
/// what the cursor looks like. No CoreImage/AppKit/SwiftUI dependency — just `CGPath`,
/// consumable from either side.
public enum CursorArrow {
    /// The pointer's natural (unscaled) height, in points, at `size == 1`.
    public static let baseHeight: CGFloat = 24

    /// A classic tilted-pointer silhouette scaled so its bounding-box height is
    /// `size` points, anchored at its tip (hotspot) at `(0, 0)`. Callers translate the
    /// returned path to the desired on-screen position; `size` itself already folds in
    /// whatever scale factor the caller wants (cursor-layer size × output-resolution
    /// scale, for export — see `RenderLoopLive`).
    public static func path(size: CGFloat) -> CGPath {
        let scale = size / baseHeight
        // A simple 7-point arrow/pointer outline (tip, down the left edge, out to the
        // tail's notch, back up to the right flag) — canonical macOS-cursor-adjacent
        // silhouette, not a pixel-exact system asset copy.
        let basePoints: [CGPoint] = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 0, y: 18),
            CGPoint(x: 4.5, y: 14.2),
            CGPoint(x: 7.6, y: 21.5),
            CGPoint(x: 10.8, y: 20.1),
            CGPoint(x: 7.7, y: 12.8),
            CGPoint(x: 13, y: 12.6)
        ]

        let path = CGMutablePath()
        let scaled = basePoints.map { CGPoint(x: $0.x * scale, y: $0.y * scale) }
        path.addLines(between: scaled)
        path.closeSubpath()
        return path
    }
}

/// Pure fade-out math for the cursor's click-highlight ring — a circle centered on the
/// click that grows and fades over `duration` seconds. Shared by export and preview for
/// the same reason `CursorArrow` is: one formula, drawn two ways.
public enum CursorClickHighlight {
    public static let duration: Double = 0.35
    public static let minRadius: Double = 20
    public static let maxRadius: Double = 36
    public static let startAlpha: Double = 0.5

    /// `elapsedSinceClick`: how long ago (in seconds) the click happened, relative to the
    /// frame/instant being drawn (`sourceTime - click.t`). Returns `nil` outside
    /// `0...duration` — the click is either in the future (shouldn't happen for a real
    /// timeline, but defensive) or has already fully faded, i.e. nothing to draw.
    /// `size` is the cursor layer's own size multiplier (`CursorLayer.size`), applied to
    /// both radius bounds so a bigger cursor gets a proportionally bigger click ring.
    public static func state(elapsedSinceClick: Double, size: Double) -> (radius: Double, alpha: Double)? {
        guard elapsedSinceClick >= 0, elapsedSinceClick <= duration else { return nil }
        let progress = duration > 0 ? elapsedSinceClick / duration : 1
        let radius = (minRadius + (maxRadius - minRadius) * progress) * size
        let alpha = startAlpha * (1 - progress)
        return (radius, alpha)
    }
}
