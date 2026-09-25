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
        let cameraOverride = state.cameraLayer.flatMap { CameraLayerLogic.override(atSource: t, in: $0) }
        let effectiveLayout = cameraOverride?.layout ?? state.cameraLayer?.layout ?? .overlay
        let effectiveColumnWidth = cameraOverride?.columnWidth ?? state.cameraLayer?.columnWidth ?? 25
        if let camera = state.cameraLayer, camera.enabled, effectiveLayout != .overlay {
            let gap = minDim * 0.025
            let cameraWidth = max(0, available.width - gap) * CGFloat(min(45, max(20, effectiveColumnWidth))) / 100
            let screenWidth = max(0, available.width - gap - cameraWidth)
            let screenX = effectiveLayout == .left ? available.minX + cameraWidth + gap : available.minX
            let slot = CGRect(x: screenX, y: available.minY, width: screenWidth, height: available.height)
            videoRect = aspectFit(aspect: width / max(1, height), in: slot)
            let cameraX = effectiveLayout == .left ? available.minX : videoRect.maxX + gap
            columnCameraRect = CGRect(x: cameraX, y: videoRect.minY, width: cameraWidth, height: videoRect.height)
        }

        // This must remain proportional because the same geometry drives a point-sized
        // editor preview and pixel-sized 720p/1080p/4K exports. The two previous mappings
        // were both wrong at opposite extremes: 48 -> 50% produced a capsule, while
        // 48 -> 4.44% was barely visible. At the maximum, 8% stays visible while leaving
        // enough straight edge for a conventional macOS-window silhouette.
        let designRadius = min(48, max(0, CGFloat(state.videoBorderRadius)))
        let radiusFraction = designRadius / 48 * Self.maximumCornerRadiusFraction
        let cornerRadius = radiusFraction * max(0, min(videoRect.width, videoRect.height))

        let transform = ZoomInterpolation.transform(at: t, regions: state.zoomRegions)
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

        let minDim = min(frameWidth, frameHeight)
        let size = CGFloat(override?.size ?? layer.size) / 100 * minDim
        let aspectRatio = override?.aspectRatio ?? layer.aspectRatio
        let aspect = layer.shape == .circle ? 1 : CGFloat(min(2, max(0.5, aspectRatio)))
        let bubbleWidth = size * min(1, aspect)
        let bubbleHeight = size / max(1, aspect)
        let rawCenterX = CGFloat(override?.x ?? layer.x) / 100 * frameWidth
        let rawCenterY = CGFloat(override?.y ?? layer.y) / 100 * frameHeight
        let centerX = min(frameWidth - bubbleWidth / 2, max(bubbleWidth / 2, rawCenterX))
        let centerY = min(frameHeight - bubbleHeight / 2, max(bubbleHeight / 2, rawCenterY))
        let rect = CGRect(x: centerX - bubbleWidth / 2, y: centerY - bubbleHeight / 2,
                          width: bubbleWidth, height: bubbleHeight)
        return (rect, override?.layout == .overlay || override == nil ? layer.shape : .rounded)
    }
    private static func aspectFit(aspect: CGFloat, in rect: CGRect) -> CGRect {
        let width = min(rect.width, rect.height * aspect)
        let height = width / max(0.001, aspect)
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

}
