import AppKit
import SwiftUI

/// Shared visual language for the editor and menu-bar UI: colors, spacing, radii, and
/// custom button styles. Pure styling constants — no view-model or business logic here.
enum Theme {

    // MARK: - Colors

    /// Qreata brand rose — matches `--accent` in the web app's `globals.css`.
    static let accent = Color(hex: "#F43F5E")
    /// Supporting orange. Currently unused for UI chrome — the app has no gradients — but
    /// kept as a brand color in case a future flat-fill use needs it.
    static let accentSecondary = Color(hex: "#FB923C")
    /// "Стоп" / destructive-action red — matches `--danger` in the web app's
    /// `globals.css`, tuned to read clearly on the app's flat light surfaces.
    static let danger = Color(hex: "#B91C1C")
    /// Zoom-badge amber — intentionally unrelated to the rose/orange brand pair.
    static let amber = Color(hex: "#F5A623")

    /// Rich near-black editor window background. Declared for reference only — no longer
    /// used by Main/Library/Editor views, which now render on `Theme.Light` (see below).
    static let editorBackground = Color(hex: "#141418")
    /// Preview canvas background — a touch lighter than the surrounding editor window,
    /// so the preview area reads as a distinct surface (Screen Studio-style). Unused by
    /// current views; superseded by `Theme.Light.canvas`.
    static let canvasBackground = Color(hex: "#1A1A20")
    /// Dark right-panel / timeline strip background, one step up from the editor bg.
    /// Unused by current views; superseded by `Theme.Light.sidebar`.
    static let sidebarBackground = Color(hex: "#1C1C21")
    /// Slightly elevated surface for cards/pills sitting on top of the editor background.
    /// Unused by current views; superseded by `Theme.Light.surface`.
    static let elevatedSurface = Color(hex: "#202027")
    /// Hairline borders on dark surfaces. Unused by current views; superseded by
    /// `Theme.Light.line`.
    static let hairline = Color.white.opacity(0.08)

    /// Thin divider between logical groups of settings rows. Unused by current views
    /// (which use `Theme.Light.separator`/`Theme.Launcher.separator` instead); kept
    /// declared alongside the other dark tokens above.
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

    // MARK: - Light design system (flat, light — matches apps/web's globals.css)
    //
    // App-wide flat/light visual language (`apps/web/app/globals.css`'s `:root` custom
    // properties) — cream background, solid white cards, flat accent fills, no gradients,
    // no glow shadows on controls. Used by every screen (library, record, editor) as of
    // the app-wide light-theme pass; `Theme.Launcher` below is now a thin alias onto this
    // namespace so the launcher's own look stays byte-for-byte identical.
    enum Light {
        /// `--bg` in globals.css.
        static let background = Color(hex: "#F7F3EE")
        /// `--panel-strong` — solid white, used for every card/control surface.
        static let surface = Color.white
        /// `--panel` — translucent white panel fill.
        static let panel = Color.white.opacity(0.82)
        /// `--sidebar` — translucent white sidebar/dock fill (effects panel, timeline).
        static let sidebar = Color.white.opacity(0.72)
        /// Preview canvas background — a neutral, slightly darker-than-`background` tone
        /// so the video card reads as a card sitting on top of it, not blended into it.
        static let canvas = Color(hex: "#ECE7E0")
        /// `--text`.
        static let textPrimary = Color(hex: "#191919")
        /// `--muted`.
        static let textMuted = Color(hex: "#6B7280")
        /// `--line`: rgba(148, 163, 184, 0.20).
        static let line = Color(red: 148.0 / 255, green: 163.0 / 255, blue: 184.0 / 255).opacity(0.20)
        /// `--accent`.
        static let accent = Color(hex: "#F43F5E")
        /// `--accent-dark` — pressed/hover state for the accent fill.
        static let accentDark = Color(hex: "#BE123C")
        /// `--accent-soft` — tint background for selected/soft-accent states.
        static let accentSoft = Color(hex: "#FFE4EA")
        /// `--ok`.
        static let ok = Color(hex: "#15803D")
        /// `--danger`.
        static let danger = Color(hex: "#B91C1C")
        /// `--shadow`, applied to floating/elevated surfaces (windows, preview card) —
        /// never to buttons/rows/cards (explicit direction: no glow/shadow decoration on
        /// plain controls).
        static let shadowColor = Color(red: 15.0 / 255, green: 23.0 / 255, blue: 42.0 / 255).opacity(0.10)

        enum Radius {
            static let control: CGFloat = 16
            static let card: CGFloat = 22
            static let pill: CGFloat = 999
        }

        /// Thin divider between logical groups of rows on a light surface.
        static var separator: some View {
            Rectangle()
                .fill(line)
                .frame(height: 1)
        }
    }

    // MARK: - Launcher design system — thin alias onto `Theme.Light`
    //
    // The launcher panel was the first surface to adopt the web app's flat/light visual
    // language (cream background, solid white cards, flat accent fills, no gradients, no
    // glow shadows). Now that the rest of the app (library/record/editor) follows the same
    // language via `Theme.Light`, this namespace is kept only so `Views/Launcher/*` doesn't
    // need touching — every member here forwards to the matching `Theme.Light` value, so
    // the launcher's look is unchanged byte-for-byte.
    enum Launcher {
        static var background: Color { Light.background }
        static var surface: Color { Light.surface }
        static var textPrimary: Color { Light.textPrimary }
        static var textMuted: Color { Light.textMuted }
        static var line: Color { Light.line }
        static var accent: Color { Light.accent }
        /// Pressed/hover state for the accent fill.
        static var accentPressed: Color { Light.accentDark }
        static var accentSoft: Color { Light.accentSoft }
        static var success: Color { Light.ok }
        static var danger: Color { Light.danger }
        /// Applied ONLY to the launcher window itself — never to buttons/rows/cards.
        static var windowShadowColor: Color { Light.shadowColor }
        static let windowShadowRadius: CGFloat = 32
        static let windowShadowY: CGFloat = 12

        enum Radius {
            static var control: CGFloat { Light.Radius.control }
            static var card: CGFloat { Light.Radius.card }
            static let window: CGFloat = 28
            static var pill: CGFloat { Light.Radius.pill }
        }

        enum Spacing {
            static let sectionGap: CGFloat = 22
            static let cardPaddingMin: CGFloat = 20
            static let cardPaddingMax: CGFloat = 26
            static let buttonHorizontal: CGFloat = 18
            static let buttonGap: CGFloat = 10
        }

        static let controlMinHeight: CGFloat = 46

        /// Thin divider between rows inside a launcher card.
        static var separator: some View { Light.separator }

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

// MARK: - Pointing-hand cursor affordance

extension View {
    /// Pushes `NSCursor.pointingHand` while the pointer is over this view, pops it on
    /// exit — the one reusable hook for "this looks clickable" across the app (rail
    /// items, top-bar/panel/transport buttons, script-panel words, library cards). Push/
    /// pop (not `.set()`) so nested/overlapping hoverable views stack correctly instead
    /// of one clobbering another's cursor on exit. macOS 14 has no SwiftUI-native
    /// `.pointerStyle` equivalent, so this goes straight to AppKit via `.onHover`.
    func pointingCursor() -> some View {
        onHover { isHovering in
            if isHovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
    }
}

// MARK: - Section card container

extension View {
    /// Effects-panel section container: flat white card, 10pt radius, 12pt padding, thin
    /// line border for definition against the panel's own light fill — purely a styling
    /// wrapper, no behavior.
    func qreataSectionCard() -> some View {
        self
            .padding(12)
            .background(Theme.Light.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sectionCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.sectionCard, style: .continuous)
                    .strokeBorder(Theme.Light.line, lineWidth: 1)
            )
    }
}

// MARK: - Button styles

/// Accent-filled primary action button (record, play, "Стоп"/"Записать"). Supports an
/// override tint so "Стоп" can render in the danger color while sharing the same shape.
/// Flat accent fill + white text reads correctly on both light and dark surfaces, so this
/// needs no light-theme rework.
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
            .pointingCursor()
    }
}

/// Secondary action button — flat white surface, dark text, thin line border. Explicit
/// `Theme.Light` colors (not `.quaternary`/`.primary` system materials) so it reads
/// correctly regardless of the user's system appearance setting.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.Light.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(Theme.Light.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .strokeBorder(Theme.Light.line, lineWidth: 1)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .pointingCursor()
    }
}

/// Circular filled accent button used for the transport bar's play/pause control. Flat
/// accent fill + white icon reads correctly on both light and dark surfaces, so this needs
/// no light-theme rework.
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
            .pointingCursor()
    }
}

/// Small circular button for secondary transport/toolbar icon actions — flat white fill,
/// dark icon, thin line border (the circular counterpart to `SecondaryButtonStyle`).
struct CircularSecondaryButtonStyle: ButtonStyle {
    var diameter: CGFloat = 28
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.Light.textPrimary)
            .frame(width: diameter, height: diameter)
            .background(Theme.Light.surface)
            .overlay(Circle().strokeBorder(Theme.Light.line, lineWidth: 1))
            .clipShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .pointingCursor()
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var qreataPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static func qreataPrimary(tint: Color) -> PrimaryButtonStyle { PrimaryButtonStyle(tint: tint) }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var qreataSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

/// Flat, full-width action button for the script panel's bottom row («Копировать
/// текст», «Убрать слова-паразиты») — same flat-white/line-border language as
/// `SecondaryButtonStyle` but tighter radius (10pt, matching the web app's smaller
/// controls) and a single-line, non-wrapping label so a long Russian label ("Убрать
/// слова-паразиты") never breaks mid-word inside the panel's 280pt width. Adds a subtle
/// hover background shift (flat web-style affordance) since these sit in a plain list
/// with no other hover cue, plus the shared `.pointingCursor()` affordance.
struct ScriptPanelActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(Theme.Light.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(isHovered ? Theme.Light.background : Theme.Light.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.Light.line, lineWidth: 1)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .onHover { isHovered = $0 }
            .pointingCursor()
    }
}

extension ButtonStyle where Self == ScriptPanelActionButtonStyle {
    static var qreataScriptPanelAction: ScriptPanelActionButtonStyle { ScriptPanelActionButtonStyle() }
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
            .pointingCursor()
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
            .pointingCursor()
    }
}

extension ButtonStyle where Self == LauncherPrimaryButtonStyle {
    static var launcherPrimary: LauncherPrimaryButtonStyle { LauncherPrimaryButtonStyle() }
}

extension ButtonStyle where Self == LauncherSecondaryButtonStyle {
    static var launcherSecondary: LauncherSecondaryButtonStyle { LauncherSecondaryButtonStyle() }
}

// MARK: - Record button (main-window top bar + library empty-state CTA)

/// Capsule, flat `Theme.accent` fill (darkens to `accentPressed` while pressed), white
/// 13pt semibold label — the single main window's primary "start recording" action. Flat
/// fill matches the web app's style (no gradients anywhere in the UI); a subtle resting
/// shadow (not a hover glow) gives it just enough lift.
struct RecordButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .background(configuration.isPressed ? Theme.Light.accentDark : Theme.accent)
            .clipShape(Capsule())
            .shadow(color: Color.black.opacity(0.12), radius: 4, y: 2)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .pointingCursor()
    }
}

extension ButtonStyle where Self == RecordButtonStyle {
    static var qreataRecord: RecordButtonStyle { RecordButtonStyle() }
}
