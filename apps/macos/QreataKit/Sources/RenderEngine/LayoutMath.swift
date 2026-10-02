import CoreGraphics
import EditModel
import Foundation

/// The resolved pixel geometry of one exported frame: where the screen video is drawn
/// (after padding), its corner radius, the active zoom scale/offset, and the camera
/// bubble's rect (or `nil` when hidden). Pure geometry — no drawing, no I/O — so it is
/// exhaustively unit-testable independent of the compositor that consumes it.
public struct FrameLayout: Equatable {
    public let videoRect: CGRect
    public let cornerRadius: CGFloat
    public let zoomScale: CGFloat
    public let zoomOffset: CGPoint
    public let bubbleRect: CGRect?
    public let bubbleShape: CameraShape?

    public init(videoRect: CGRect, cornerRadius: CGFloat, zoomScale: CGFloat, zoomOffset: CGPoint,
                bubbleRect: CGRect?, bubbleShape: CameraShape?) {
        self.videoRect = videoRect
        self.cornerRadius = cornerRadius
        self.zoomScale = zoomScale
        self.zoomOffset = zoomOffset
        self.bubbleRect = bubbleRect
        self.bubbleShape = bubbleShape
    }
}

/// Canonical pixel-geometry math for one exported frame, shared by the export compositor.
/// Mirrors the live-preview zoom-offset formula (`PreviewPlayerView`) but resolved in
/// output pixels rather than SwiftUI view points. Padding/corner-radius pixel canon is
/// fixed here (Plan 4) and the live preview will be reconciled to it in Plan 5.
public enum LayoutMath {
    /// At the end of the 0...48 UI range the corner consumes 8% of the inset video's
    /// short side. With a continuous curve this reads like a macOS window/card rather
    /// than cutting a conspicuous quarter-circle out of the recording.
    private static let maximumCornerRadiusFraction: CGFloat = 0.08

    public static func frameLayout(atSource t: Double, state: EditState,
                                    outputWidth: Int, outputHeight: Int) -> FrameLayout {
        let width = CGFloat(outputWidth)
        let height = CGFloat(outputHeight)
        let minDim = min(width, height)

        let inset = CGFloat(state.videoPadding) / 100 * minDim * 0.25
        let available = CGRect(x: inset, y: inset,
                                width: max(0, width - 2 * inset),
                                height: max(0, height - 2 * inset))

        var videoRect = aspectFit(aspect: width / max(1, height), in: available)
        var columnCameraRect: CGRect?
        if let camera = state.cameraLayer, camera.enabled {
            let base = CameraLayoutOverride(range: TimeRange(start: 0, end: .greatestFiniteMagnitude),
                                            layout: camera.layout, x: camera.x, y: camera.y,
                                            size: camera.size, aspectRatio: camera.aspectRatio,
                                            columnWidth: camera.columnWidth)
            let current = CameraLayerLogic.override(atSource: t, in: camera)
            let transition = layoutTransition(atSource: t, layer: camera)
            let target = current ?? base
            let progress = transition?.progress ?? 1
            let from = transition?.from ?? target
            let fromRects = columnRects(from.layout, width: from.columnWidth, aspect: width / max(1, height), available: available, minDim: minDim)
            let targetRects = columnRects(target.layout, width: target.columnWidth, aspect: width / max(1, height), available: available, minDim: minDim)
            videoRect = lerp(fromRects.video, targetRects.video, progress)
            if let fromCamera = fromRects.camera, let targetCamera = targetRects.camera {
                columnCameraRect = lerp(fromCamera, targetCamera, progress)
            } else if progress >= 0.5 {
                columnCameraRect = targetRects.camera
            } else {
                columnCameraRect = fromRects.camera
            }
        }

        // This must remain proportional because the same geometry drives a point-sized
        // editor preview and pixel-sized 720p/1080p/4K exports. The two previous mappings
        // were both wrong at opposite extremes: 48 -> 50% produced a capsule, while
        // 48 -> 4.44% was barely visible. At the maximum, 8% stays visible while leaving
        // enough straight edge for a conventional macOS-window silhouette.
        let designRadius = min(48, max(0, CGFloat(state.videoBorderRadius)))
        let radiusFraction = designRadius / 48 * Self.maximumCornerRadiusFraction
        let cornerRadius = radiusFraction * max(0, min(videoRect.width, videoRect.height))

        let transform = ZoomInterpolation.transform(at: state.screenImageTime(at: t), regions: state.zoomRegions)
        let zoomScale = CGFloat(transform.scale)
        let zoomOffset = Self.zoomOffset(scale: zoomScale, focusX: CGFloat(transform.focusX),
                                          focusY: CGFloat(transform.focusY), videoRect: videoRect)

        var bubble = Self.bubble(atSource: t, layer: state.cameraLayer, frameWidth: width, frameHeight: height)

        if let columnCameraRect, bubble != nil { bubble = (columnCameraRect, .rounded) }

        return FrameLayout(videoRect: videoRect, cornerRadius: cornerRadius,
                            zoomScale: zoomScale, zoomOffset: zoomOffset,
                            bubbleRect: bubble?.rect, bubbleShape: bubble?.shape)
    }

    /// Same formula as the live preview's zoom pan (`PreviewPlayerView.zoomOffset`),
    /// resolved against `videoRect`'s pixel dimensions instead of SwiftUI view points.
    private static func zoomOffset(scale: CGFloat, focusX: CGFloat, focusY: CGFloat,
                                    videoRect: CGRect) -> CGPoint {
        let overhangX = (scale - 1) * videoRect.width / 2
        let overhangY = (scale - 1) * videoRect.height / 2
        let rawOffsetX = (50 - focusX) / 100 * (scale - 1) * videoRect.width
        let rawOffsetY = (50 - focusY) / 100 * (scale - 1) * videoRect.height
        let offsetX = min(abs(overhangX), max(-abs(overhangX), rawOffsetX))
        let offsetY = min(abs(overhangY), max(-abs(overhangY), rawOffsetY))
        return CGPoint(x: offsetX, y: offsetY)
    }

    private static func bubble(atSource t: Double, layer: CameraLayer?,
                                frameWidth: CGFloat, frameHeight: CGFloat) -> (rect: CGRect, shape: CameraShape)? {
        guard let layer, CameraLayerLogic.isVisible(layer, atSource: t) else { return nil }
        let override = CameraLayerLogic.override(atSource: t, in: layer)
        let transition = layoutTransition(atSource: t, layer: layer)
        let progress = transition?.progress ?? 1
        let from = transition?.from

        let minDim = min(frameWidth, frameHeight)
        let targetSize = override?.size ?? layer.size
        let targetAspect = override?.aspectRatio ?? layer.aspectRatio
        let sizeValue = (from?.size ?? targetSize) + (targetSize - (from?.size ?? targetSize)) * Double(progress)
        let aspectValue = (from?.aspectRatio ?? targetAspect) + (targetAspect - (from?.aspectRatio ?? targetAspect)) * Double(progress)
        let size = CGFloat(sizeValue) / 100 * minDim
        let aspectRatio = aspectValue
        let aspect = layer.shape == .circle ? 1 : CGFloat(min(2, max(0.5, aspectRatio)))
        let bubbleWidth = size * min(1, aspect)
        let bubbleHeight = size / max(1, aspect)
        let targetX = override?.x ?? layer.x
        let targetY = override?.y ?? layer.y
        let xValue = (from?.x ?? targetX) + (targetX - (from?.x ?? targetX)) * Double(progress)
        let yValue = (from?.y ?? targetY) + (targetY - (from?.y ?? targetY)) * Double(progress)
        let rawCenterX = CGFloat(xValue) / 100 * frameWidth
        let rawCenterY = CGFloat(yValue) / 100 * frameHeight
        let centerX = min(frameWidth - bubbleWidth / 2, max(bubbleWidth / 2, rawCenterX))
        let centerY = min(frameHeight - bubbleHeight / 2, max(bubbleHeight / 2, rawCenterY))
        let rect = CGRect(x: centerX - bubbleWidth / 2, y: centerY - bubbleHeight / 2,
                          width: bubbleWidth, height: bubbleHeight)
        return (rect, override?.layout == .overlay || override == nil ? layer.shape : .rounded)
    }

    private static func layoutTransition(atSource t: Double, layer: CameraLayer)
        -> (from: CameraLayoutOverride, progress: CGFloat)? {
        guard let current = CameraLayerLogic.override(atSource: t, in: layer) else { return nil }
        let duration = 0.35
        let raw = (t - current.range.start) / duration
        guard raw < 1 else { return nil }
        let previous = layer.layoutOverrides
            .filter { $0.range.end <= current.range.start }
            .max { $0.range.end < $1.range.end }
        let from = previous ?? CameraLayoutOverride(
            range: TimeRange(start: 0, end: 0), layout: layer.layout,
            x: layer.x, y: layer.y, size: layer.size,
            aspectRatio: layer.aspectRatio, columnWidth: layer.columnWidth)
        let clamped = min(1, max(0, raw))
        let eased = clamped * clamped * (3 - 2 * clamped)
        return (from, CGFloat(eased))
    }

    private static func columnRects(_ layout: CameraLayout, width: Double, aspect: CGFloat,
                                    available: CGRect, minDim: CGFloat)
        -> (video: CGRect, camera: CGRect?) {
        guard layout != .overlay else { return (aspectFit(aspect: aspect, in: available), nil) }
        let gap = minDim * 0.025
        let cameraWidth = max(0, available.width - gap) * CGFloat(min(45, max(20, width))) / 100
        let screenWidth = max(0, available.width - gap - cameraWidth)
        let screenX = layout == .left ? available.minX + cameraWidth + gap : available.minX
        let slot = CGRect(x: screenX, y: available.minY, width: screenWidth, height: available.height)
        let video = aspectFit(aspect: aspect, in: slot)
        let cameraX = layout == .left ? available.minX : video.maxX + gap
        return (video, CGRect(x: cameraX, y: video.minY, width: cameraWidth, height: video.height))
    }

    private static func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t,
               y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t,
               height: a.height + (b.height - a.height) * t)
    }
    private static func aspectFit(aspect: CGFloat, in rect: CGRect) -> CGRect {
        let width = min(rect.width, rect.height * aspect)
        let height = width / max(0.001, aspect)
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

}
