import EditModel
import Foundation

/// A color in the 0...1 linear component range, independent of any imaging framework
/// (`CIColor`/`NSColor` construction happens in `BackgroundImageLive`, which is untested
/// by design — this struct is what the pure parsing logic here can be tested against).
public struct RGBA: Equatable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    /// Fallback color used whenever a `BackgroundState` fails to parse into something
    /// renderable (missing/garbage hex, missing image URL): a dark neutral (`#141418`)
    /// rather than failing the render.
    public static let darkDefault = RGBA(r: 0x14.hexComponent, g: 0x14.hexComponent, b: 0x18.hexComponent, a: 1)
}

private extension Int {
    var hexComponent: Double { Double(self) / 255.0 }
}

/// The fully-resolved, renderer-agnostic description of one edited project's background —
/// what `BackgroundState` (raw, UI-facing strings) parses down to. Kept pure so the parsing
/// rules (hex formats, fallback behavior, path resolution) are exhaustively unit-testable;
/// turning a spec into pixels is `BackgroundImageLive`'s job.
public enum BackgroundSpec: Equatable {
    case solid(RGBA)
    case gradient(from: RGBA, to: RGBA, angleDegrees: Double)
    case blurPlaceholder
    case image(URL)

    /// Parses a project's `BackgroundState` into a `BackgroundSpec`. `projectURL` resolves
    /// `imageUrl` when it isn't already an absolute URL (e.g. a plain filename or relative
    /// path stored alongside the project). Never throws: any malformed input degrades to
    /// `.solid(.darkDefault)` rather than blocking a render.
    public static func parse(_ state: BackgroundState, projectURL: URL) -> BackgroundSpec {
        switch state.type {
        case .solid:
            return .solid(RGBA.parseHex(state.color))
        case .gradient:
            let from = RGBA.parseHex(state.gradientFrom)
            let to = RGBA.parseHex(state.gradientTo)
            return .gradient(from: from, to: to, angleDegrees: state.gradientAngle ?? 0)
        case .blur:
            return .blurPlaceholder
        case .image:
            guard let raw = state.imageUrl, !raw.isEmpty else {
                return .solid(.darkDefault)
            }
            if let url = URL(string: raw), url.scheme != nil {
                return .image(url)
            }
            if raw.hasPrefix("/") {
                return .image(URL(fileURLWithPath: raw))
            }
            return .image(projectURL.appendingPathComponent(raw))
        }
    }

    /// The line endpoints (in `0..<width` / `0..<height` pixel space) a linear gradient at
    /// `angleDegrees` should span, CSS-`linear-gradient`-style: `0°` runs horizontally
    /// left-to-right, `90°` runs vertically bottom-to-top (i.e. standard math convention,
    /// counter-clockwise from the positive x-axis, in a y-up coordinate space — which is
    /// what Core Image's `CIImage`/`CIFilter` space is). The projection radius
    /// (`halfWidth·|cos θ| + halfHeight·|sin θ|`) is the standard rectangle-diagonal
    /// method: it reduces to exactly `halfWidth`/`halfHeight` on the axis-aligned angles
    /// and spans the full box at 45°-style diagonals.
    public static func gradientEndpoints(angleDegrees: Double, width: Double, height: Double)
        -> (start: (x: Double, y: Double), end: (x: Double, y: Double)) {
        let radians = angleDegrees * .pi / 180
        let dx = cos(radians)
        let dy = sin(radians)
        let halfWidth = width / 2
        let halfHeight = height / 2
        let radius = halfWidth * abs(dx) + halfHeight * abs(dy)
        let centerX = halfWidth
        let centerY = halfHeight
        let start = (x: centerX - dx * radius, y: centerY - dy * radius)
        let end = (x: centerX + dx * radius, y: centerY + dy * radius)
        return (start, end)
    }
}

private extension RGBA {
    /// Parses a `#RGB`/`#RRGGBB` hex string (with or without the leading `#`,
    /// case-insensitive) into an opaque `RGBA`. Any missing, malformed, or wrong-length
    /// input yields `.darkDefault`.
    static func parseHex(_ raw: String?) -> RGBA {
        guard let raw else { return .darkDefault }
        var hex = raw
        if hex.hasPrefix("#") { hex.removeFirst() }
        hex = hex.lowercased()

        switch hex.count {
        case 3:
            guard let r = hexDigit(hex, at: 0), let g = hexDigit(hex, at: 1), let b = hexDigit(hex, at: 2) else {
                return .darkDefault
            }
            return RGBA(r: Double(r * 17) / 255, g: Double(g * 17) / 255, b: Double(b * 17) / 255, a: 1)
        case 6:
            guard let value = UInt32(hex, radix: 16) else { return .darkDefault }
            let r = Double((value >> 16) & 0xFF) / 255
            let g = Double((value >> 8) & 0xFF) / 255
            let b = Double(value & 0xFF) / 255
            return RGBA(r: r, g: g, b: b, a: 1)
        default:
            return .darkDefault
        }
    }

    private static func hexDigit(_ hex: String, at index: Int) -> Int? {
        let char = hex[hex.index(hex.startIndex, offsetBy: index)]
        return char.hexDigitValue
    }
}
