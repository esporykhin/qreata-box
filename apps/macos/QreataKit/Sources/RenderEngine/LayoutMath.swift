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
    public static func frameLayout(atSource t: Double, state: EditState,
                                    outputWidth: Int, outputHeight: Int) -> FrameLayout {
        let width = CGFloat(outputWidth)
        let height = CGFloat(outputHeight)
        let minDim = min(width, height)

        let inset = CGFloat(state.videoPadding) / 100 * minDim * 0.25
        let videoRect = CGRect(x: inset, y: inset,
                                width: max(0, width - 2 * inset),
                                height: max(0, height - 2 * inset))

        // The 0...48 control is a design radius, not a percentage of the frame. Its value
        // is expressed at a 1080p reference: 36 means roughly 36 output pixels on a 1080p
        // video, scales to 72 at 4K, and scales down by the same factor in the editor
        // preview. The previous geometric mapping made 48 equal half the frame height,
        // turning landscape video into a capsule. Resolve against the inset content so
        // padding keeps the same visual proportion, and clamp persisted/tampered values.
        let designRadius = min(48, max(0, CGFloat(state.videoBorderRadius)))
        let contentScale = max(0, min(videoRect.width, videoRect.height)) / 1080
        let cornerRadius = min(designRadius * contentScale,
                               max(0, min(videoRect.width, videoRect.height)) / 2)

        let transform = ZoomInterpolation.transform(at: t, regions: state.zoomRegions)
        let zoomScale = CGFloat(transform.scale)
        let zoomOffset = Self.zoomOffset(scale: zoomScale, focusX: CGFloat(transform.focusX),
                                          focusY: CGFloat(transform.focusY), videoRect: videoRect)

        let bubble = Self.bubble(atSource: t, layer: state.cameraLayer, frameWidth: width, frameHeight: height)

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

        let minDim = min(frameWidth, frameHeight)
        let size = CGFloat(layer.size) / 100 * minDim
        let half = size / 2

        let rawCenterX = CGFloat(layer.x) / 100 * frameWidth
        let rawCenterY = CGFloat(layer.y) / 100 * frameHeight
        let centerX = min(frameWidth - half, max(half, rawCenterX))
        let centerY = min(frameHeight - half, max(half, rawCenterY))

        let rect = CGRect(x: centerX - half, y: centerY - half, width: size, height: size)
        return (rect, layer.shape)
    }
}
