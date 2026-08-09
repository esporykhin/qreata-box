import Foundation

/// The resolved zoom transform (scale + focus point) at a given point in time.
public struct ZoomTransform: Equatable {
    public var scale: Double
    public var focusX: Double
    public var focusY: Double

    public init(scale: Double, focusX: Double, focusY: Double) {
        self.scale = scale
        self.focusX = focusX
        self.focusY = focusY
    }
}

/// Canonical zoom-transform interpolation semantics, shared by the live
/// preview and the export renderer.
///
/// Outside all regions the transform is identity (scale 1, focus centered
/// at 50/50). Inside a region, scale and focus ramp from identity to the
/// region's target over `easeIn` seconds (smoothstep easing) and ramp back
/// to identity over the final `easeOut` seconds. If `easeIn + easeOut`
/// would exceed the region's duration, both ramps are compressed
/// proportionally so they still fit.
public enum ZoomInterpolation {
    public static func transform(at sourceTime: Double, regions: [ZoomRegion]) -> ZoomTransform {
        guard let region = activeRegion(at: sourceTime, regions: regions) else {
            return ZoomTransform(scale: 1, focusX: 50, focusY: 50)
        }
        let p = progress(at: sourceTime, in: region)
        return ZoomTransform(scale: mix(1, region.zoom, p),
                              focusX: mix(50, region.x, p),
                              focusY: mix(50, region.y, p))
    }

    /// Smoothstep easing curve: `t*t*(3-2*t)`, clamped to `[0, 1]`.
    public static func smoothstep(_ t: Double) -> Double {
        let c = min(1, max(0, t))
        return c * c * (3 - 2 * c)
    }

    static func activeRegion(at t: Double, regions: [ZoomRegion]) -> ZoomRegion? {
        regions.first { t >= $0.startTime && t <= $0.endTime }
    }

    /// Ramp durations for a region, compressed proportionally when
    /// `easeIn + easeOut` would exceed the region's duration.
    static func rampWindows(for region: ZoomRegion) -> (rampIn: Double, rampOut: Double) {
        let duration = region.endTime - region.startTime
        let total = region.easeIn + region.easeOut
        guard total > duration, total > 0 else { return (region.easeIn, region.easeOut) }
        return (region.easeIn * duration / total, region.easeOut * duration / total)
    }

    /// Combined ease-in/ease-out progress (0–1) at time `t` within `region`.
    static func progress(at t: Double, in region: ZoomRegion) -> Double {
        let (rampIn, rampOut) = rampWindows(for: region)
        let inProgress = rampIn > 0 ? smoothstep((t - region.startTime) / rampIn) : 1
        let outProgress = rampOut > 0 ? smoothstep((region.endTime - t) / rampOut) : 1
        return min(inProgress, outProgress)
    }

    static func mix(_ a: Double, _ b: Double, _ p: Double) -> Double {
        a + (b - a) * p
    }
}
