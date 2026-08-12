import CoreGraphics
import EditModel

/// The self-view/bubble's on-screen "вид" — круг / квадрат / прямоугольник (user-facing
/// labels), driving BOTH the standalone launcher window's own geometry
/// (`LauncherWindowController`) and the recording-time camera bubble
/// (`CameraPreviewWindowController`), plus mapping onto the SAME shape model the editor's
/// camera layer already uses (`EditModel.CameraShape`) so a recording started with a given
/// look keeps that look once it lands in the editor.
///
/// The mapping onto `CameraShape` is intentionally NOT circle→circle, square→square,
/// rectangle→rectangle — `CameraShape` only has three cases (`circle`, `rounded`, `square`)
/// and the editor already renders `.square` as a plain, non-square `Rectangle()` (its own
/// "Прямоуг." picker label — see `PreviewPlayerView.cameraShape(_:)`) and `.rounded` as a
/// `RoundedRectangle` (its "Скругл." label). So the launcher's "квадрат" (a squarish bubble
/// with soft corners) is the editor's `.rounded`, and the launcher's "прямоугольник" (the
/// portrait self-view card) is the editor's `.square`.
public enum LauncherSelfViewShape: String, CaseIterable, Codable, Equatable {
    case circle
    case square
    case rectangle

    /// User-facing label for the "Вид" chip row.
    public var label: String {
        switch self {
        case .circle: "Круг"
        case .square: "Квадрат"
        case .rectangle: "Прямоуг."
        }
    }

    /// The `EditModel.CameraShape` this look maps onto — see this type's doc comment for
    /// why it isn't a 1:1 name match.
    public var cameraShape: CameraShape {
        switch self {
        case .circle: .circle
        case .square: .rounded
        case .rectangle: .square
        }
    }
}

/// The self-view/bubble's on-screen size — S / M / L.
public enum LauncherSelfViewSize: String, CaseIterable, Codable, Equatable {
    case small
    case medium
    case large

    public var label: String {
        switch self {
        case .small: "S"
        case .medium: "M"
        case .large: "L"
        }
    }
}

/// Resolved geometry for a `(shape, size)` pair: the content size the window/bubble should
/// be, and how it should be masked. Pure — no AppKit/SwiftUI dependency — so
/// `LauncherWindowController` and `CameraPreviewWindowController` can both consume it, and
/// it's fully unit-testable without a window server.
public struct LauncherSelfViewGeometry: Equatable {
    public let contentSize: CGSize
    /// `true` for `.circle` — the content view should be masked with a corner radius of
    /// exactly half its (square) width/height, i.e. a true circle, not just a rounded rect.
    public let isCircularMask: Bool
    /// Corner radius to apply to `contentSize` — half the width for `.circle` (a circle),
    /// a small fixed radius for `.square`/`.rectangle` (matching the existing card look).
    public let cornerRadius: CGFloat
    /// Extra horizontal padding for overlaid control rows (shape/size chips, bottom device
    /// bar). Zero for rectangular masks; for `.circle` the mask narrows toward the top and
    /// bottom, so rows near those edges must be inset or the circle clips them — the exact
    /// defect the launcher-settings redesign exists to fix.
    public let controlHorizontalInset: CGFloat
    /// Extra vertical padding pushing the top control rows down and the bottom bar up,
    /// away from the circle's shallow chord regions. Zero for rectangular masks.
    public let controlVerticalInset: CGFloat

    public init(contentSize: CGSize, isCircularMask: Bool, cornerRadius: CGFloat,
                controlHorizontalInset: CGFloat = 0, controlVerticalInset: CGFloat = 0) {
        self.contentSize = contentSize
        self.isCircularMask = isCircularMask
        self.cornerRadius = cornerRadius
        self.controlHorizontalInset = controlHorizontalInset
        self.controlVerticalInset = controlVerticalInset
    }

    /// Portrait card's existing fixed corner radius (`LauncherWindowController.cornerRadius`,
    /// pre-dating shape/size controls) — kept as the non-circular default so `.rectangle` /
    /// `.medium` (the old-default combination) resolves to EXACTLY the old window geometry.
    public static let cardCornerRadius: CGFloat = 24

    /// Resolves the content size + mask for a given shape/size pair.
    ///
    /// Rectangle sizes preserve the original 340×470 portrait aspect ratio (~0.7234); the
    /// `.medium` rectangle is pixel-identical to the pre-shape/size fixed window size, so
    /// existing saved-frame/placement behavior is unaffected for anyone who never touches
    /// the new controls. Square/circle sizes are simple 1:1 boxes, sized to roughly bracket
    /// the rectangle sizes so all three shapes feel like the same "scale".
    public static func resolve(shape: LauncherSelfViewShape, size: LauncherSelfViewSize) -> LauncherSelfViewGeometry {
        let contentSize: CGSize
        switch shape {
        case .rectangle:
            switch size {
            case .small: contentSize = CGSize(width: 280, height: 387)
            case .medium: contentSize = CGSize(width: 340, height: 470)
            case .large: contentSize = CGSize(width: 400, height: 553)
            }
        case .square, .circle:
            let side: CGFloat
            switch size {
            case .small: side = 260
            case .medium: side = 320
            case .large: side = 380
            }
            contentSize = CGSize(width: side, height: side)
        }

        switch shape {
        case .circle:
            // Insets keep control rows inside the circle's chord at their height: at
            // ~12% from an edge vertically, the chord spans ~65% of the diameter, so a
            // 16% horizontal inset per side leaves the rows fully visible with margin.
            return LauncherSelfViewGeometry(contentSize: contentSize,
                                             isCircularMask: true,
                                             cornerRadius: contentSize.width / 2,
                                             controlHorizontalInset: contentSize.width * 0.16,
                                             controlVerticalInset: contentSize.width * 0.12)
        case .square, .rectangle:
            return LauncherSelfViewGeometry(contentSize: contentSize,
                                             isCircularMask: false,
                                             cornerRadius: cardCornerRadius)
        }
    }
}
