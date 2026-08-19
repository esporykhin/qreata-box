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
        /// Main-window search field.
        static let field: CGFloat = 8
    }

    // MARK: - Launcher design system (flat, light — matches apps/web's globals.css)
    //
    // The launcher panel used to share the editor's dark theme (`editorBackground`,
    // `sidebarBackground`, etc. above). Per explicit direction, the launcher now follows
    // the WEB APP's flat/light visual language instead (`apps/web/app/globals.css`'s
    // `:root` custom properties) — cream background, solid white cards, flat accent fills,
    // no gradients, no glow shadows. Scoped under this namespace and used ONLY by
    // `Views/Launcher/*` so the editor's own dark surfaces (still using the constants
    // above) are unaffected.
    enum Launcher {
        /// `--bg` in globals.css.
        static let background = Color(hex: "#F7F3EE")
        /// `--panel-strong` — solid white, used for every card/control surface.
        static let surface = Color.white
        /// `--text`.
        static let textPrimary = Color(hex: "#191919")
        /// `--muted`.
        static let textMuted = Color(hex: "#6B7280")
        /// `--line`: rgba(148, 163, 184, 0.20).
        static let line = Color(red: 148.0 / 255, green: 163.0 / 255, blue: 184.0 / 255).opacity(0.20)
        /// `--accent`.
        static let accent = Color(hex: "#F43F5E")
        /// `--accent-dark` — pressed/hover state for the accent fill.
        static let accentPressed = Color(hex: "#BE123C")
        /// `--accent-soft` — tint background for selected/soft-accent states.
        static let accentSoft = Color(hex: "#FFE4EA")
        /// `--ok`.
        static let success = Color(hex: "#15803D")
        /// `--danger`.
        static let danger = Color(hex: "#B91C1C")
        /// `--shadow`, applied ONLY to the launcher window itself — never to buttons/rows/
        /// cards (explicit direction: no glow/shadow decoration on controls).
        static let windowShadowColor = Color(red: 15.0 / 255, green: 23.0 / 255, blue: 42.0 / 255).opacity(0.10)
        static let windowShadowRadius: CGFloat = 32
        static let windowShadowY: CGFloat = 12

        enum Radius {
            static let control: CGFloat = 16
            static let card: CGFloat = 22
            static let window: CGFloat = 28
            static let pill: CGFloat = 999
        }

        enum Spacing {
            static let sectionGap: CGFloat = 22
            static let cardPaddingMin: CGFloat = 20
            static let cardPaddingMax: CGFloat = 26
            static let buttonHorizontal: CGFloat = 18
            static let buttonGap: CGFloat = 10
        }

        static let controlMinHeight: CGFloat = 46

        /// Thin divider between rows inside a launcher card — the light-theme counterpart
        /// to `Theme.separator`.
        static var separator: some View {
            Rectangle()
                .fill(line)
                .frame(height: 1)
        }

        /// Uppercase, tracked section label ("ИСТОЧНИК", "КАМЕРА", …) above a launcher card.
        static func sectionLabel(_ title: String) -> some View {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(textMuted)
        }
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

// MARK: - Launcher button styles (flat, light — see `Theme.Launcher`)

/// Flat accent-filled primary action button for the launcher ("Записать") — solid fill,
/// white semibold text, NO gradient, NO shadow; darkens to `accentPressed` while held.
struct LauncherPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, Theme.Launcher.Spacing.buttonHorizontal)
            .frame(maxWidth: .infinity)
            .frame(minHeight: Theme.Launcher.controlMinHeight)
            .background(configuration.isPressed ? Theme.Launcher.accentPressed : Theme.Launcher.accent)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// White fill + 1px line border + primary-text secondary button for the launcher.
struct LauncherSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.Launcher.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Theme.Launcher.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous)
                    .strokeBorder(Theme.Launcher.line, lineWidth: 1)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

extension ButtonStyle where Self == LauncherPrimaryButtonStyle {
    static var launcherPrimary: LauncherPrimaryButtonStyle { LauncherPrimaryButtonStyle() }
}

extension ButtonStyle where Self == LauncherSecondaryButtonStyle {
    static var launcherSecondary: LauncherSecondaryButtonStyle { LauncherSecondaryButtonStyle() }
}

// MARK: - Record button (main-window top bar + library empty-state CTA)

/// Capsule, accent → accentSecondary gradient fill, white 13pt semibold label — the
/// single main window's primary "start recording" action. Glows on hover, compresses
/// slightly while pressed; both states are pure presentation, no behavior change.
struct RecordButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .background(
                LinearGradient(colors: [Theme.accent, Theme.accentSecondary],
                               startPoint: .leading, endPoint: .trailing)
            )
            .clipShape(Capsule())
            .shadow(color: isHovering ? Theme.accent.opacity(0.5) : .clear, radius: 10)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: isHovering)
    }
}

extension ButtonStyle where Self == RecordButtonStyle {
    static var qreataRecord: RecordButtonStyle { RecordButtonStyle() }
}
