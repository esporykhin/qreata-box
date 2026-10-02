import Foundation
import CoreGraphics

public enum PrivacyEditingMath {
    /// Screen image rect after aspect fit, zoom and pan, in preview-local coordinates.
    public static func imageRect(videoRect: CGRect, sourceSize: CGSize, zoom: CGFloat, offset: CGPoint,
                                 fill: Bool = false) -> CGRect {
        guard sourceSize.width > 0, sourceSize.height > 0 else { return videoRect }
        let sx = videoRect.width / sourceSize.width, sy = videoRect.height / sourceSize.height
        let scale = (fill ? max(sx, sy) : min(sx, sy)) * zoom
        let size = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        return CGRect(x: videoRect.midX + offset.x - size.width / 2,
                      y: videoRect.midY + offset.y - size.height / 2, width: size.width, height: size.height)
    }

    public static func normalized(_ rect: CGRect, in image: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        let clipped = rect.standardized.intersection(image)
        guard !clipped.isNull else { return .zero }
        return CGRect(x: (clipped.minX - image.minX) / image.width, y: (clipped.minY - image.minY) / image.height,
                      width: clipped.width / image.width, height: clipped.height / image.height)
    }

    public enum TimeDrag { case move, start, end }
    /// Work in edited time so moving a block keeps its visible duration across cuts/speed changes.
    public static func timing(_ region: PrivacyRegion, drag: TimeDrag, delta: Double,
                              segments: [EditSegment], minimum: Double = 1 / 30) -> PrivacyRegion {
        let total = Timeline.editedDuration(segments)
        guard total > 0, delta.isFinite else { return region }
        let minLength = min(minimum, total)
        var start = Timeline.editedTime(forSource: region.start, in: segments)
        var end = Timeline.editedTime(forSource: region.end ?? segments.last?.end ?? 0, in: segments)
        switch drag {
        case .move:
            let length = min(total, max(minLength, end - start))
            start = min(total - length, max(0, start + delta)); end = start + length
        case .start: start = min(max(0, end - minLength), max(0, start + delta))
        case .end: end = max(min(total, start + minLength), min(total, end + delta))
        }
        var result = region
        result.start = Timeline.sourceTime(forEdited: start, in: segments)
        result.end = Timeline.sourceTime(forEdited: end, in: segments)
        return result
    }
}
