import CoreGraphics
import CoreImage
import EditModel
import Foundation

/// One mark drawn over the screen while recording. Geometry is normalized to the frame it
/// is rendered into (top-left origin), so the same value produces the same picture in the
/// on-screen overlay and in the captured pixels at any backing scale.
public struct ScreenAnnotation: Equatable, Sendable {
    public enum Shape: String, CaseIterable, Sendable { case freehand, arrow, rectangle }
    public var shape: Shape
    /// Freehand: the whole path. Arrow/rectangle: only the first and last points are used.
    public var points: [CGPoint]
    public var red: Double
    public var green: Double
    public var blue: Double
    public var opacity: Double
    /// Stroke width as a fraction of the frame height.
    public var lineWidth: Double
    public var glow: Bool

    public init(shape: Shape, points: [CGPoint], red: Double, green: Double, blue: Double,
                opacity: Double = 1, lineWidth: Double, glow: Bool = false) {
        self.shape = shape; self.points = points
        self.red = red; self.green = green; self.blue = blue
        self.opacity = opacity; self.lineWidth = lineWidth; self.glow = glow
    }
}

/// Everything the recorder burns into a frame on behalf of the recording-time tools.
/// `revision` changes whenever the picture would change, including a fading laser stroke.
public struct ScreenAnnotationSnapshot: Equatable, Sendable {
    public var revision: Int
    public var annotations: [ScreenAnnotation]
    public var blurRegions: [PrivacyRegion]

    public init(revision: Int, annotations: [ScreenAnnotation] = [], blurRegions: [PrivacyRegion] = []) {
        self.revision = revision; self.annotations = annotations; self.blurRegions = blurRegions
    }
}

public enum AnnotationRenderer {
    /// Draws into a context whose origin is the top-left corner with y growing downward
    /// (a flipped `NSView`, or the bitmap prepared by `overlay`).
    public static func draw(_ annotations: [ScreenAnnotation], in context: CGContext, size: CGSize) {
        for annotation in annotations where annotation.opacity > 0.003 && !annotation.points.isEmpty {
            let width = strokeWidth(annotation, size: size)
            let points = annotation.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            let color = CGColor(srgbRed: annotation.red, green: annotation.green, blue: annotation.blue, alpha: 1)
            context.saveGState()
            // One transparency layer per mark: overlapping parts of a translucent stroke
            // (a marker crossing itself, an arrow's shaft under its head) blend once.
            context.setAlpha(min(1, annotation.opacity))
            if annotation.glow { context.setShadow(offset: .zero, blur: width * 1.6, color: color) }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setStrokeColor(color); context.setFillColor(color)
            context.setLineWidth(width); context.setLineCap(.round); context.setLineJoin(.round)
            switch annotation.shape {
            case .freehand: drawFreehand(points, width: width, in: context)
            case .arrow: drawArrow(from: points[0], to: points[points.count - 1], width: width, in: context)
            case .rectangle: drawRectangle(from: points[0], to: points[points.count - 1], width: width, in: context)
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    /// Pixel bounds (top-left origin) that can be touched by the marks, clipped to the frame.
    public static func bounds(of annotations: [ScreenAnnotation], size: CGSize) -> CGRect {
        var result = CGRect.null
        for annotation in annotations where annotation.opacity > 0.003 && !annotation.points.isEmpty {
            let xs = annotation.points.map { $0.x * size.width }, ys = annotation.points.map { $0.y * size.height }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
                  minX.isFinite, maxX.isFinite, minY.isFinite, maxY.isFinite else { continue }
            // Covers round caps, the arrow head and the glow radius.
            let margin = strokeWidth(annotation, size: size) * 6 + 2
            result = result.union(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                .insetBy(dx: -margin, dy: -margin))
        }
        guard !result.isNull else { return .null }
        return result.integral.intersection(CGRect(origin: .zero, size: size))
    }

    /// A transparent image in Core Image coordinates for a frame of `size` pixels, or nil
    /// when nothing is visible. Only the touched bounds are rasterized, so a few strokes on
    /// a 4K frame never allocate a full-frame bitmap.
    public static func overlay(_ annotations: [ScreenAnnotation], size: CGSize) -> CIImage? {
        let box = bounds(of: annotations, size: size)
        guard !box.isNull, box.width >= 1, box.height >= 1,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(box.width), height: Int(box.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.translateBy(x: 0, y: box.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -box.minX, y: -box.minY)
        draw(annotations, in: context, size: size)
        guard let image = context.makeImage() else { return nil }
        return CIImage(cgImage: image)
            .transformed(by: CGAffineTransform(translationX: box.minX, y: size.height - box.maxY))
    }

    private static func strokeWidth(_ annotation: ScreenAnnotation, size: CGSize) -> CGFloat {
        let width = annotation.lineWidth * size.height
        return width.isFinite ? max(1, width) : 1
    }

    private static func drawFreehand(_ points: [CGPoint], width: CGFloat, in context: CGContext) {
        guard points.count > 1 else {
            let point = points[0]
            context.fillEllipse(in: CGRect(x: point.x - width / 2, y: point.y - width / 2, width: width, height: width))
            return
        }
        context.beginPath()
        context.move(to: points[0])
        // Quadratic segments through midpoints smooth the raw mouse samples.
        for index in 1..<points.count - 1 {
            let mid = CGPoint(x: (points[index].x + points[index + 1].x) / 2,
                              y: (points[index].y + points[index + 1].y) / 2)
            context.addQuadCurve(to: mid, control: points[index])
        }
        context.addLine(to: points[points.count - 1])
        context.strokePath()
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, width: CGFloat, in context: CGContext) {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0.5 else { return drawFreehand([start], width: width, in: context) }
        let ux = dx / length, uy = dy / length
        let head = min(max(width * 4.5, 10), length * 0.6)
        let half = head * 0.42
        let base = CGPoint(x: end.x - ux * head, y: end.y - uy * head)
        context.beginPath()
        context.move(to: start)
        context.addLine(to: CGPoint(x: end.x - ux * head * 0.8, y: end.y - uy * head * 0.8))
        context.strokePath()
        context.beginPath()
        context.move(to: end)
        context.addLine(to: CGPoint(x: base.x - uy * half, y: base.y + ux * half))
        context.addLine(to: CGPoint(x: base.x + uy * half, y: base.y - ux * half))
        context.closePath()
        context.fillPath()
    }

    private static func drawRectangle(from start: CGPoint, to end: CGPoint, width: CGFloat, in context: CGContext) {
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(end.x - start.x), height: abs(end.y - start.y))
        guard rect.width > 0.5, rect.height > 0.5 else { return }
        let radius = min(width * 1.5, min(rect.width, rect.height) / 2)
        context.beginPath()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.strokePath()
    }
}
