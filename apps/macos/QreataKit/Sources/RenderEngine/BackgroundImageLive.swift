import CoreImage
import Foundation

/// Turns a pure `BackgroundSpec` into pixels. Kept separate from `BackgroundSpec.swift`
/// (and named with the `Live` suffix) because it talks to Core Image / the filesystem and
/// so is excluded from the coverage gate — the parsing logic it consumes is fully tested
/// in `BackgroundSpecTests`.
public enum BackgroundImageLive {

    /// Renders `spec` to a `CIImage` filling `width`×`height`. `.image` reads the file
    /// with aspect-fill cropping; any failure to load it (missing file, unsupported
    /// format, etc.) falls back to the same dark solid used for unparseable
    /// `BackgroundState`s, so a bad background never fails the whole render.
    public static func makeImage(spec: BackgroundSpec, width: Int, height: Int) -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        switch spec {
        case .solid(let rgba):
            return solidImage(rgba, extent: extent)
        case .gradient(let from, let to, let angleDegrees):
            return gradientImage(from: from, to: to, angleDegrees: angleDegrees, width: width, height: height)
        case .blurPlaceholder:
            return solidImage(.darkDefault, extent: extent)
        case .image(let url):
            return imageFromFile(url, extent: extent) ?? solidImage(.darkDefault, extent: extent)
        }
    }

    private static func solidImage(_ rgba: RGBA, extent: CGRect) -> CIImage {
        let color = CIColor(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
        return CIImage(color: color).cropped(to: extent)
    }

    private static func gradientImage(from: RGBA, to: RGBA, angleDegrees: Double, width: Int, height: Int) -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let endpoints = BackgroundSpec.gradientEndpoints(angleDegrees: angleDegrees, width: Double(width), height: Double(height))
        guard let filter = CIFilter(name: "CILinearGradient") else {
            return solidImage(from, extent: extent)
        }
        filter.setValue(CIVector(x: endpoints.start.x, y: endpoints.start.y), forKey: "inputPoint0")
        filter.setValue(CIVector(x: endpoints.end.x, y: endpoints.end.y), forKey: "inputPoint1")
        filter.setValue(CIColor(red: from.r, green: from.g, blue: from.b, alpha: from.a), forKey: "inputColor0")
        filter.setValue(CIColor(red: to.r, green: to.g, blue: to.b, alpha: to.a), forKey: "inputColor1")
        guard let output = filter.outputImage else {
            return solidImage(from, extent: extent)
        }
        return output.cropped(to: extent)
    }

    private static func imageFromFile(_ url: URL, extent: CGRect) -> CIImage? {
        guard let source = CIImage(contentsOf: url) else { return nil }
        let sourceExtent = source.extent
        guard sourceExtent.width > 0, sourceExtent.height > 0 else { return nil }

        // Aspect-fill: scale so the source covers the target extent on both axes, then
        // crop to it.
        let scale = max(extent.width / sourceExtent.width, extent.height / sourceExtent.height)
        let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaledExtent = scaled.extent
        let offsetX = (scaledExtent.width - extent.width) / 2
        let offsetY = (scaledExtent.height - extent.height) / 2
        let translated = scaled.transformed(by: CGAffineTransform(translationX: -scaledExtent.minX - offsetX,
                                                                    y: -scaledExtent.minY - offsetY))
        return translated.cropped(to: extent)
    }
}
