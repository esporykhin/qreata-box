import CoreGraphics
import EditModel

/// Top-left desktop coordinates throughout; independent of AppKit/AX for testing.
enum ElementPrivacyGeometry {
    static func subtract(_ covering: CGRect, from rect: CGRect) -> [CGRect] {
        let overlap = rect.intersection(covering)
        guard !overlap.isNull, !overlap.isEmpty else { return [rect] }
        return [CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: overlap.minY - rect.minY),
                CGRect(x: rect.minX, y: overlap.maxY, width: rect.width, height: rect.maxY - overlap.maxY),
                CGRect(x: rect.minX, y: overlap.minY, width: overlap.minX - rect.minX, height: overlap.height),
                CGRect(x: overlap.maxX, y: overlap.minY, width: rect.maxX - overlap.maxX, height: overlap.height)]
            .filter { $0.width > 0 && $0.height > 0 }
    }
    static func visibleRects(_ rect: CGRect, clip: CGRect, covering: [CGRect]) -> [CGRect] {
        let clipped = rect.intersection(clip)
        guard !clipped.isNull, !clipped.isEmpty else { return [] }
        return covering.reduce([clipped]) { pieces, cover in pieces.flatMap { subtract(cover, from: $0) } }
    }
    static func region(_ rect: CGRect, capture: CGRect, id: String) -> PrivacyRegion? {
        let clipped = rect.intersection(capture)
        guard capture.width > 0, capture.height > 0, !clipped.isNull, !clipped.isEmpty else { return nil }
        return PrivacyRegion(id: id, x: (clipped.minX - capture.minX) / capture.width,
                             y: (clipped.minY - capture.minY) / capture.height,
                             width: clipped.width / capture.width, height: clipped.height / capture.height,
                             strength: 28)
    }
}
