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
    static let amber = Color(hex: "#C77A13")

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
        static let row: CGFloat = 12
        static let md: CGFloat = 20
        static let lg: CGFloat = 32
        static let group: CGFloat = 24
    }

    // MARK: - Radii

    enum Radius {
        static let swatch: CGFloat = 6
        static let control: CGFloat = 8
        static let card: CGFloat = 12
        static let segment: CGFloat = 8
        static let sectionCard: CGFloat = 12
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
        static let panel = Color.white
        /// `--sidebar` — translucent white sidebar/dock fill (effects panel, timeline).
        static let sidebar = Color(hex: "#EFEAE3")
        static let sunken = Color(hex: "#EFEAE3")
        /// Preview canvas background — a neutral, slightly darker-than-`background` tone
        /// so the video card reads as a card sitting on top of it, not blended into it.
        static let canvas = Color(hex: "#E4DED5")
        /// `--text`.
        static let textPrimary = Color(hex: "#17171A")
        /// `--muted`.
        static let textSecondary = Color(hex: "#5A5C62")
        static let textMuted = Color(hex: "#8A8C92")
        static let disabled = Color(hex: "#A4A6AC")
        /// `--line`: rgba(148, 163, 184, 0.20).
        static let line = Color(hex: "#E2DDD5")
        static let lineSoft = Color(hex: "#EFEAE3")
        /// Resting track/fill for branded toggles, sliders, and segmented controls.
        static let controlFill = Color(hex: "#EFEAE3")
        /// `--accent`.
        static let accent = Color(hex: "#F43F5E")
        /// `--accent-dark` — pressed/hover state for the accent fill.
        static let accentDark = Color(hex: "#BE123C")
        /// `--accent-soft` — tint background for selected/soft-accent states.
        static let accentSoft = Color(hex: "#FDE7EC")
        /// `--ok`.
        static let ok = Color(hex: "#15803D")
        /// `--danger`.
        static let danger = Color(hex: "#B91C1C")
        /// `--shadow`, applied to floating/elevated surfaces (windows, preview card) —
        /// never to buttons/rows/cards (explicit direction: no glow/shadow decoration on
        /// plain controls).
        static let shadowColor = Color(red: 15.0 / 255, green: 23.0 / 255, blue: 42.0 / 255).opacity(0.10)

        enum Shadow {
            static let level1 = Color.black.opacity(0.08)
            static let level2 = Color.black.opacity(0.12)
            static let level3 = Color.black.opacity(0.16)
        }

        enum Radius {
            static let control: CGFloat = 8
            static let card: CGFloat = 12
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
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Light.textSecondary)
                .frame(width: 18, height: 18)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Light.textPrimary)
        }
    }
}

// MARK: - Cursor affordances

/// An AppKit cursor rectangle hosted over a SwiftUI control.
///
/// `onHover` + `NSCursor.push()`/`pop()` is stateful and consequently fragile in a
/// declarative hierarchy: a view may be removed, disabled, or covered before it receives
/// its matching hover-exit event. That leaves an unmatched cursor on AppKit's global
/// stack, or pops a cursor which belongs to an ancestor. Cursor rectangles are owned by
/// the window instead, so AppKit recomputes the appropriate cursor whenever the pointer
/// crosses, resizes, or invalidates this view.
private struct QreataCursorRect: NSViewRepresentable {
    let cursor: NSCursor

    func makeNSView(context: Context) -> QreataCursorRectView {
        QreataCursorRectView(cursor: cursor)
    }

    func updateNSView(_ nsView: QreataCursorRectView, context: Context) {
        nsView.cursor = cursor
    }
}

private final class QreataCursorRectView: NSView {
    var cursor: NSCursor {
        didSet {
            guard oldValue !== cursor else { return }
            window?.invalidateCursorRects(for: self)
        }
    }

    init(cursor: NSCursor) {
        self.cursor = cursor
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        cursor = .arrow
        super.init(coder: coder)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let cursorRect = bounds.intersection(visibleRect)
        guard !cursorRect.isNull, !cursorRect.isEmpty else { return }
        addCursorRect(cursorRect, cursor: cursor)
    }

    override func layout() {
        super.layout()
        window?.invalidateCursorRects(for: self)
    }
}

private struct QreataCursorModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    let cursor: NSCursor

    func body(content: Content) -> some View {
        content.overlay {
            // Disabled controls deliberately publish `.arrow`; otherwise an enclosing
            // pointing-hand cursor rect can make unavailable actions look clickable.
            // The overlay contributes only a cursor rect and never intercepts input.
            QreataCursorRect(cursor: isEnabled ? cursor : .arrow)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Shows the standard pointing hand for enabled controls that perform an action.
    func pointingCursor() -> some View {
        modifier(QreataCursorModifier(cursor: .pointingHand))
    }

    /// Shows the horizontal resize cursor for timeline edges and custom sliders.
    func horizontalResizeCursor() -> some View {
        modifier(QreataCursorModifier(cursor: .resizeLeftRight))
    }
}

// MARK: - Section card container

extension View {
    /// Effects-panel section container: flat white card, 10pt radius, 12pt padding, thin
    /// line border for definition against the panel's own light fill — purely a styling
    /// wrapper, no behavior.
    func qreataSectionCard() -> some View {
        self
            .padding(.vertical, Theme.Spacing.sm)
    }

    /// Branded field chrome used instead of AppKit's system rounded-border appearance.
    func qreataField() -> some View {
        self
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Theme.Light.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Theme.Light.background)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                    .strokeBorder(Theme.Light.line, lineWidth: 1)
            )
    }
}

// MARK: - Branded effects-panel controls

/// A compact switch with explicit Qreata colors; unlike the platform checkbox it looks
/// identical in every macOS appearance and across every effects section.
struct QreataToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 10) {
                configuration.label
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Light.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn
                              ? Theme.Light.textPrimary
                              : (isHovered ? Theme.Light.textMuted.opacity(0.28) : Theme.Light.controlFill))
                        .frame(width: 38, height: 22)
                    Circle()
                        .fill(.white)
                        .frame(width: 16, height: 16)
                        .padding(3)
                        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                }
                .animation(.easeOut(duration: 0.16), value: configuration.isOn)
            }
            .contentShape(Rectangle())
            .background(isHovered ? Theme.Light.sunken.opacity(0.65) : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.42)
        .onHover { isHovered = isEnabled && $0 }
        .pointingCursor()
    }
}

extension ToggleStyle where Self == QreataToggleStyle {
    static var qreata: QreataToggleStyle { QreataToggleStyle() }
}

/// Custom slider track/thumb used throughout the effects panel. The native `Slider`
/// inherits macOS tint, tick, and focus visuals; this one stays inside the app's flat
/// cream/rose design language while retaining keyboard accessibility actions.
struct QreataSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    @State private var isHovered = false

    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 0.01) {
        _value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let progress = CGFloat((clampedValue - range.lowerBound) / max(range.upperBound - range.lowerBound, 0.000_001))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.Light.controlFill)
                    .frame(height: 5)
                Capsule()
                    .fill(Theme.Light.textPrimary)
                    .frame(width: max(5, width * progress), height: 5)
                Circle()
                    .fill(Theme.Light.surface)
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(isHovered ? Theme.Light.textPrimary : Theme.Light.line, lineWidth: 1))
                    .shadow(color: .black.opacity(isHovered ? 0.18 : 0.12), radius: isHovered ? 4 : 3, y: 1)
                    .scaleEffect(isHovered ? 1.08 : 1)
                    .offset(x: min(max(0, width * progress - 9), max(0, width - 18)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                setValue(at: gesture.location.x, width: width)
            })
        }
        .frame(minWidth: 70, minHeight: 22, maxHeight: 22)
        .onHover { isHovered = $0 }
        .accessibilityElement()
        .accessibilityLabel(QreataL10n.tr("accessibility.value"))
        .accessibilityValue(String(format: "%.2f", value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = quantized(value + step)
            case .decrement: value = quantized(value - step)
            @unknown default: break
            }
        }
        .horizontalResizeCursor()
    }

    private var clampedValue: Double {
        min(range.upperBound, max(range.lowerBound, value))
    }

    private func setValue(at x: CGFloat, width: CGFloat) {
        let progress = min(1, max(0, Double(x / width)))
        value = quantized(range.lowerBound + progress * (range.upperBound - range.lowerBound))
    }

    private func quantized(_ raw: Double) -> Double {
        let clamped = min(range.upperBound, max(range.lowerBound, raw))
        guard step > 0 else { return clamped }
        let steps = ((clamped - range.lowerBound) / step).rounded()
        return min(range.upperBound, max(range.lowerBound, range.lowerBound + steps * step))
    }
}

/// Flat segmented control that avoids the AppKit `NSSegmentedControl` chrome.
struct QreataSegmentedPicker<Value: Hashable>: View {
    @Binding private var selection: Value
    private let options: [(value: Value, title: String)]
    private let columns: Int?

    init(selection: Binding<Value>, options: [(Value, String)], columns: Int? = nil) {
        _selection = selection
        self.options = options.map { (value: $0.0, title: $0.1) }
        self.columns = columns
    }

    var body: some View {
        Group {
            if let columns, columns > 0 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
                    optionButtons
                }
            } else {
                HStack(spacing: 4) {
                    optionButtons
                }
            }
        }
        .padding(3)
        .background(Theme.Light.controlFill)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Theme.Light.line, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var optionButtons: some View {
        ForEach(Array(options.enumerated()), id: \.offset) { _, option in
            let selected = selection == option.value
            Button(option.title) { selection = option.value }
                .buttonStyle(QreataSegmentButtonStyle(isSelected: selected))
        }
    }
}

private struct QreataSegmentButtonStyle: ButtonStyle {
    let isSelected: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .padding(.horizontal, 4)
            .foregroundStyle(isSelected ? Theme.Light.textPrimary : Theme.Light.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(segmentBackground)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous))
            .shadow(color: isSelected ? Theme.Light.shadowColor.opacity(0.72) : .clear, radius: 3, y: 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .onHover { isHovered = $0 }
            .pointingCursor()
    }

    private var segmentBackground: Color {
        if isSelected { return Theme.Light.surface }
        return isHovered ? Theme.Light.surface.opacity(0.58) : .clear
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
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.88)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(tint.opacity(isHovered ? 0.86 : 1))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .strokeBorder(.white.opacity(isHovered ? 0.22 : 0), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = isEnabled && $0 }
            .pointingCursor()
    }
}

/// Secondary action button — flat white surface, dark text, thin line border. Explicit
/// `Theme.Light` colors (not `.quaternary`/`.primary` system materials) so it reads
/// correctly regardless of the user's system appearance setting.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.88)
            .foregroundStyle(isHovered ? Theme.Light.accentDark : Theme.Light.textPrimary)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(isHovered ? Theme.Light.accentSoft.opacity(0.72) : Theme.Light.background)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .strokeBorder(isHovered ? Theme.Light.accent.opacity(0.42) : Theme.Light.line, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = isEnabled && $0 }
            .pointingCursor()
    }
}

/// Soft-accent action used for optional automation next to a stronger primary action.
/// It is intentionally borderless: the tinted fill communicates clickability without
/// making every panel look like a grid of form fields.
struct TonalButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.88)
            .foregroundStyle(isHovered ? Theme.Light.accentDark : Theme.Light.accent)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(isHovered ? Theme.Light.accentSoft : Theme.Light.accentSoft.opacity(0.62))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = isEnabled && $0 }
            .pointingCursor()
    }
}

/// Compact icon-only destructive action for list rows.
struct DestructiveIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isHovered ? .white : Theme.Light.danger)
            .frame(width: 30, height: 30)
            .background(isHovered ? Theme.Light.danger : Theme.Light.danger.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = isEnabled && $0 }
            .pointingCursor()
    }
}

/// Low-emphasis compact toolbar action used for split/delete and similar inline commands.
struct CompactButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(isHovered ? Theme.Light.accentDark : Theme.Light.textPrimary)
            .padding(.horizontal, 11)
            .frame(minHeight: 30)
            .background(isHovered ? Theme.Light.accentSoft : Theme.Light.background)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isHovered ? Theme.Light.accent.opacity(0.36) : Theme.Light.line, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .onHover { isHovered = isEnabled && $0 }
            .pointingCursor()
    }
}

/// Circular filled accent button used for the transport bar's play/pause control. Flat
/// accent fill + white icon reads correctly on both light and dark surfaces, so this needs
/// no light-theme rework.
struct CircularAccentButtonStyle: ButtonStyle {
    var diameter: CGFloat = 36
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: diameter, height: diameter)
            .background(isHovered ? Theme.Light.accentDark : Theme.accent)
            .clipShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .scaleEffect(isHovered ? 1.04 : 1)
            .onHover { isHovered = isEnabled && $0 }
            .pointingCursor()
    }
}

/// Small circular button for secondary transport/toolbar icon actions — flat white fill,
/// dark icon, thin line border (the circular counterpart to `SecondaryButtonStyle`).
struct CircularSecondaryButtonStyle: ButtonStyle {
    var diameter: CGFloat = 28
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.Light.textPrimary)
            .frame(width: diameter, height: diameter)
            .background(isHovered ? Theme.Light.accentSoft : Theme.Light.surface)
            .overlay(Circle().strokeBorder(isHovered ? Theme.Light.accent.opacity(0.32) : Theme.Light.line, lineWidth: 1))
            .clipShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .scaleEffect(isHovered ? 1.04 : 1)
            .onHover { isHovered = isEnabled && $0 }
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

extension ButtonStyle where Self == TonalButtonStyle {
    static var qreataTonal: TonalButtonStyle { TonalButtonStyle() }
}

extension ButtonStyle where Self == DestructiveIconButtonStyle {
    static var qreataDestructiveIcon: DestructiveIconButtonStyle { DestructiveIconButtonStyle() }
}

extension ButtonStyle where Self == CompactButtonStyle {
    static var qreataCompact: CompactButtonStyle { CompactButtonStyle() }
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
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isHovered ? Theme.Light.accentDark : Theme.Light.textPrimary)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(isHovered ? Theme.Light.accentSoft.opacity(0.72) : Theme.Light.background)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isHovered ? Theme.Light.accent.opacity(0.40) : Theme.Light.line, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .onHover { isHovered = isEnabled && $0 }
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
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, Theme.Launcher.Spacing.buttonHorizontal)
            .frame(maxWidth: .infinity)
            .frame(minHeight: Theme.Launcher.controlMinHeight)
            .background(isHovered || configuration.isPressed ? Theme.Launcher.accentPressed : Theme.Launcher.accent)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .onHover { isHovered = isEnabled && $0 }
            .pointingCursor()
    }
}

/// White fill + 1px line border + primary-text secondary button for the launcher.
struct LauncherSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(isHovered ? Theme.Light.accentDark : Theme.Launcher.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(isHovered ? Theme.Light.accentSoft.opacity(0.72) : Theme.Light.background)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isHovered ? Theme.Light.accent.opacity(0.42) : Theme.Launcher.line, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .onHover { isHovered = isEnabled && $0 }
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
