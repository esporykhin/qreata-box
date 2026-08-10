import Foundation

/// Pure math behind dragging a zoom-region badge directly on the timeline (move the whole
/// region, or resize one edge) — Screen-Studio-style direct manipulation, as opposed to the
/// effects panel's fine-tuning sliders (which stay, for precise adjustment).
///
/// A drag happens in **edited-pixel space** (the timeline view converts a drag's pixel
/// delta to an edited-time delta via `TimelineGeometry`, which is a simple linear scale —
/// no `EditModel` dependency needed for that half), but `ZoomRegion.startTime`/`endTime`
/// are **source** times. Converting one edited-time delta into the right source-time
/// change is *not* just "add the delta" once cuts are involved: two points that are, say,
/// 2 edited-seconds apart can be far more than 2 source-seconds apart if a cut sits between
/// them. The correct conversion re-derives the shifted point's *edited* position, then maps
/// that through `Timeline.sourceTime(forEdited:in:)` — the same segment-aware walk
/// `Timeline`/`TimelineView`'s own trim-handle math already uses — rather than shifting the
/// source value directly.
public enum ZoomDragMath {
    /// Moves `sourceTime` by `deltaEditedSeconds` (a delta measured in **edited**-timeline
    /// seconds — e.g. from a drag's pixel delta), returning the resulting **source** time.
    /// Converts by walking edited→source→(shift)→edited→source so cuts between the
    /// original point and the shifted point are accounted for correctly.
    public static func sourceTime(afterEditedDelta deltaEditedSeconds: Double,
                                  fromSource sourceTime: Double,
                                  segments: [EditSegment]) -> Double {
        let editedTime = Timeline.editedTime(forSource: sourceTime, in: segments)
        return Timeline.sourceTime(forEdited: editedTime + deltaEditedSeconds, in: segments)
    }

    /// Moves the whole region by `deltaEditedSeconds`, preserving its (source-time)
    /// duration exactly — computed once from `startTime`'s shift, then reapplied to
    /// `endTime`, rather than shifting both edges independently (which could let a cut
    /// between them silently change the duration). Clamped so `startTime` never goes
    /// negative; `endTime` moves along with it, so duration is preserved even at that
    /// clamp.
    public static func move(startTime: Double, endTime: Double, deltaEditedSeconds: Double,
                            segments: [EditSegment]) -> (startTime: Double, endTime: Double) {
        let duration = endTime - startTime
        let shiftedStart = sourceTime(afterEditedDelta: deltaEditedSeconds, fromSource: startTime, segments: segments)
        let newStart = max(0, shiftedStart)
        return (newStart, newStart + duration)
    }

    /// Resizes by moving `startTime` only (`endTime` fixed), clamped so the resulting
    /// duration never drops below `minDuration` and `startTime` never goes negative.
    public static func resizeStart(startTime: Double, endTime: Double, deltaEditedSeconds: Double,
                                   segments: [EditSegment],
                                   minDuration: Double = Timeline.minSegmentLength) -> (startTime: Double, endTime: Double) {
        let proposed = sourceTime(afterEditedDelta: deltaEditedSeconds, fromSource: startTime, segments: segments)
        let clamped = min(max(0, proposed), endTime - minDuration)
        return (clamped, endTime)
    }

    /// Resizes by moving `endTime` only (`startTime` fixed), clamped so the resulting
    /// duration never drops below `minDuration`.
    public static func resizeEnd(startTime: Double, endTime: Double, deltaEditedSeconds: Double,
                                 segments: [EditSegment],
                                 minDuration: Double = Timeline.minSegmentLength) -> (startTime: Double, endTime: Double) {
        let proposed = sourceTime(afterEditedDelta: deltaEditedSeconds, fromSource: endTime, segments: segments)
        let clamped = max(proposed, startTime + minDuration)
        return (startTime, clamped)
    }
}
