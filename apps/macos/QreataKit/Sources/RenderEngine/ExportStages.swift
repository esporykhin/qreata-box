import CoreGraphics
import Foundation

/// Maps a stage-local progress fraction (`0...1`, as reported by whatever is doing the
/// work — `RenderLoopLive`, an `AVAssetExportSession`, ...) into that stage's slice of
/// the overall export's `0...1` progress. Pure arithmetic, kept separate from
/// `ExporterLive`'s orchestration so the mapping itself is exhaustively unit-testable
/// without any IO.
public enum ProgressMap {

    /// `fraction` is clamped to `0...1` first, so a caller that reports slightly outside
    /// that range (a rounding blip from an `AVAssetExportSession`, say) never produces an
    /// overall progress value outside `range`.
    public static func stage(_ fraction: Double, into range: ClosedRange<Double>) -> Double {
        let clamped = min(1, max(0, fraction))
        return range.lowerBound + clamped * (range.upperBound - range.lowerBound)
    }
}

/// Which stages a single export runs, and the overall-progress slice each one owns.
/// Video always runs; audio mixing and muxing are skipped together whenever the render
/// has no audio to place (`ExportStages.plan(hasAudioInsertions:)` derives this from
/// `AudioMixPlanner.insertions(plan:).isEmpty` — pure data, no IO, so the "what runs"
/// decision is unit-testable independent of `ExporterLive`'s actual muxing).
public struct ExportStagePlan: Equatable {
    public let videoRange: ClosedRange<Double>
    public let audioRange: ClosedRange<Double>?
    public let muxRange: ClosedRange<Double>?

    public var hasAudio: Bool { audioRange != nil }
}

public enum ExportStages {
    /// Video (`RenderLoopLive`) owns the first 70% of overall progress — it's by far the
    /// most expensive stage (a full per-frame Core Image composite pass).
    public static let videoRange: ClosedRange<Double> = 0...0.7
    /// Audio mixing (`AudioMixBuilderLive` + an `AVAssetExportSession` to m4a) owns the
    /// next 15%.
    public static let audioRange: ClosedRange<Double> = 0.7...0.85
    /// Muxing the rendered video with the mixed audio owns the final 15%.
    public static let muxRange: ClosedRange<Double> = 0.85...1.0

    /// `hasAudioInsertions` is whether `AudioMixPlanner.insertions(plan:)` produced
    /// anything at all — when it's empty there is nothing to mix or mux, so both those
    /// stages are skipped and the rendered video *is* the output (renamed into place).
    public static func plan(hasAudioInsertions: Bool) -> ExportStagePlan {
        ExportStagePlan(videoRange: videoRange,
                         audioRange: hasAudioInsertions ? audioRange : nil,
                         muxRange: hasAudioInsertions ? muxRange : nil)
    }
}

/// Converts a top-left-origin, y-down rect (`LayoutMath`'s convention — matching SwiftUI,
/// which its tests and the live-preview reuse depend on, so `LayoutMath` itself keeps
/// producing y-down geometry) into Core Image's coordinate space, which is y-up with the
/// origin at the bottom-left. Pure geometry, no CI/CG types beyond `CGRect`/`CGFloat`, so
/// it's unit-testable independent of the compositor (`RenderLoopLive`) that applies it at
/// the CI consumption boundary.
///
/// `y' = inHeight - rect.maxY`: the rect's top edge in y-down space (`rect.minY`, i.e.
/// closest to the frame's visual top) becomes the *higher* y-up coordinate
/// (`y' + rect.height`), and its bottom edge (`rect.maxY`) becomes the lower one (`y'`) —
/// so the rect keeps its visual position when the origin flips. Width/height are
/// unchanged; only the vertical position moves.
public enum CoordinateFlip {
    public static func ciRect(_ rect: CGRect, inHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: inHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Same flip as `ciRect`, for a single point (e.g. the cursor overlay's on-screen
    /// position, recorded top-left-origin in `cursor.json`) rather than a rect —
    /// `ciRect`'s formula (`inHeight - rect.maxY`) reduces to exactly this for a
    /// zero-size rect, so the two stay consistent by construction.
    public static func ciPoint(_ point: CGPoint, inHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: inHeight - point.y)
    }
}
