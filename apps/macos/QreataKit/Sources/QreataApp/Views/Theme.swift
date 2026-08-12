import SwiftUI

/// Shared visual language for the editor and menu-bar UI: colors, spacing, radii, and
/// custom button styles. Pure styling constants — no view-model or business logic here.
enum Theme {

    // MARK: - Colors

    /// Qreata brand rose — matches `--accent` in the web app's `globals.css`.
    static let accent = Color(hex: "#F43F5E")
    /// Supporting orange, used with `accent` for the segment-block gradient (mirrors the
    /// web app's `linear-gradient(135deg, #f43f5e 0%, #fb923c 100%)`).
    static let accentSecondary = Color(hex: "#FB923C")
    /// "Стоп" / destructive-action red — a touch deeper than the brand rose so it still
    /// reads as distinct from `accent`.
    static let danger = Color(hex: "#E11D48")
    /// Zoom-badge amber — intentionally unrelated to the rose/orange brand pair.
    static let amber = Color(hex: "#F5A623")

    /// Rich near-black editor window background.
    static let editorBackground = Color(hex: "#141418")
    /// Preview canvas background — a touch lighter than the surrounding editor window,
    /// so the preview area reads as a distinct surface (Screen Studio-style).
    static let canvasBackground = Color(hex: "#1A1A20")
    /// Dark right-panel / timeline strip background, one step up from the editor bg.
    static let sidebarBackground = Color(hex: "#1C1C21")
    /// Slightly elevated surface for cards/pills sitting on top of the editor background.
    static let elevatedSurface = Color(hex: "#202027")
    /// Hairline borders on dark surfaces.
    static let hairline = Color.white.opacity(0.08)

    /// Thin divider between logical groups of settings rows (launcher settings card).
    static var separator: some View {
        Rectangle()
            .fill(hairline)
            .frame(height: 0.5)
    }

    // MARK: - Spacing

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
    }

    // MARK: - Radii

    enum Radius {
        static let control: CGFloat = 6
        static let card: CGFloat = 12
        static let swatch: CGFloat = 6
        static let segment: CGFloat = 8
        /// Effects-panel section cards.
        static let sectionCard: CGFloat = 10
    }

    // MARK: - Typography

    /// Uppercase, tertiary section header used in the effects panel.
    static func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.tertiary)
    }

    /// Section header with a leading SF Symbol, used by the effects-panel section cards.
    static func sectionHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            sectionHeader(title)
        }
        .foregroundStyle(.tertiary)
    }
}

// MARK: - Section card container

extension View {
    /// Effects-panel section container: elevated card (#1C1C21), 10pt radius, 12pt
    /// padding — purely a styling wrapper, no behavior.
    func qreataSectionCard() -> some View {
        self
            .padding(12)
            .background(Theme.sidebarBackground)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sectionCard, style: .continuous))
    }
}

// MARK: - Button styles

/// Accent-filled primary action button (record, play, "Стоп"/"Записать"). Supports an
/// override tint so "Стоп" can render in the danger color while sharing the same shape.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(tint)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
    }
}

/// Translucent secondary action button — quaternary-material fill, primary-colored label.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
    }
}

/// Circular filled accent button used for the transport bar's play/pause control.
struct CircularAccentButtonStyle: ButtonStyle {
    var diameter: CGFloat = 36
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: diameter, height: diameter)
            .background(Theme.accent)
            .clipShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
    }
}

/// Small translucent circular button for secondary transport/toolbar icon actions.
struct CircularSecondaryButtonStyle: ButtonStyle {
    var diameter: CGFloat = 28
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: diameter, height: diameter)
            .background(.quaternary)
            .clipShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var qreataPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static func qreataPrimary(tint: Color) -> PrimaryButtonStyle { PrimaryButtonStyle(tint: tint) }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var qreataSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

extension ButtonStyle where Self == CircularAccentButtonStyle {
    static var qreataCircularAccent: CircularAccentButtonStyle { CircularAccentButtonStyle() }
}

extension ButtonStyle where Self == CircularSecondaryButtonStyle {
    static var qreataCircularSecondary: CircularSecondaryButtonStyle { CircularSecondaryButtonStyle() }
}
