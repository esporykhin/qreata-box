import CoreImage
import EditModel

/// Pure Core Image compositing math for a camera-bubble virtual-background effect: the
/// person stays in front of either a blurred version of the same frame or a solid color,
/// blended in via a precomputed segmentation mask. Split out of `RenderLoopLive` (where
/// this used to be a private `VirtualBackground` enum) so the SAME math drives both the
/// offline export (`RenderLoopLive.FrameCompositor`) and the live camera-bubble preview
/// (`CameraPreviewWindowController`) — the two must never visibly disagree about what an
/// effect looks like.
///
/// Deliberately does NOT own mask computation (`PersonSegmentationLive.mask(for:)`) or any
/// throttling/caching of it — the export loop wants a mask every frame, the live preview
/// wants one every other frame with the previous frame's mask reused in between. Callers
/// own that policy; this type only knows how to blend an already-computed mask.
///
/// `Live`-suffixed (even though there is nothing here that touches system frameworks
/// beyond Core Image) to match this module's convention that CI-graph-building code with
/// no pure inputs/outputs worth asserting on pixel-by-pixel is excluded from the coverage
/// gate — see `RenderLoopLive`'s own doc comment for the same rationale.
public enum CameraEffectCompositor {
    /// Blends `source` over `effect`'s background image using `mask` (white = person,
    /// from `PersonSegmentationLive.mask(for:)`). Returns `source` unchanged when `mask`
    /// is `nil` (Vision found no result, or the caller has no mask yet) — a missing mask
    /// never blocks the frame, it just skips the effect for that frame.
    public static func apply(_ effect: CameraBackgroundEffect, to source: CIImage, mask: CIImage?) -> CIImage {
        guard let mask else { return source }
        let background = backgroundImage(for: effect, source: source)
        return source.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: mask
        ])
    }

    private static func backgroundImage(for effect: CameraBackgroundEffect, source: CIImage) -> CIImage {
        switch effect {
        case .blur(let intensity):
            return blurredImage(source, intensity: intensity)
        case .color(let hex):
            return CIImage(color: ciColor(hex: hex)).cropped(to: source.extent)
        }
    }

    private static func blurredImage(_ source: CIImage, intensity: Double) -> CIImage {
        source
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: intensity * 20])
            .cropped(to: source.extent)
    }

    /// Parses a `#RGB`/`#RRGGBB` hex string; malformed input falls back to opaque black
    /// rather than failing the render.
    private static func ciColor(hex raw: String) -> CIColor {
        var hex = raw
        if hex.hasPrefix("#") { hex.removeFirst() }
        hex = hex.lowercased()

        let components: (r: Int, g: Int, b: Int)?
        switch hex.count {
        case 3:
            components = shortHexDigits(hex).map { (r: $0.r * 17, g: $0.g * 17, b: $0.b * 17) }
        case 6:
            if let value = UInt32(hex, radix: 16) {
                components = (Int((value >> 16) & 0xFF), Int((value >> 8) & 0xFF), Int(value & 0xFF))
            } else {
                components = nil
            }
        default:
            components = nil
        }

        guard let components else { return CIColor.black }
        return CIColor(red: Double(components.r) / 255, green: Double(components.g) / 255,
                        blue: Double(components.b) / 255, alpha: 1)
    }

    private static func shortHexDigits(_ hex: String) -> (r: Int, g: Int, b: Int)? {
        let chars = Array(hex)
        guard chars.count == 3,
              let r = chars[0].hexDigitValue, let g = chars[1].hexDigitValue, let b = chars[2].hexDigitValue else {
            return nil
        }
        return (r, g, b)
    }
}
