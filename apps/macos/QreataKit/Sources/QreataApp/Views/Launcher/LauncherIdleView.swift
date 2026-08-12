import AppKit
import EditModel
import Recorder
import SwiftUI

/// The idle-state content of the Loom-style launcher panel (`LauncherView`): a live
/// self-preview (raw camera, or composited through the chosen virtual background — see
/// `SelfPreviewController`), a full-width "Записать" button, and a row of three compact
/// "chip" buttons (screen/quality/cursor, camera, microphone). Tapping a chip expands an
/// IN-APP accordion section below the chip row — never a system `NSMenu`/popover (see
/// `AccordionCard`'s doc comment for why).
///
/// DELIBERATELY COMPACT: the panel used to grow tall enough to run off the bottom of the
/// screen — direct user feedback on a live build ("занимает всё место на экране"). It was
/// then rebuilt around three `NSMenu`-backed chips, which fixed the height but brought a
/// new complaint ("настройки можно сделать интерфейсно нормальными и в общем стиле, а не
/// системные"): a system menu's grey chrome and blue selection highlight clash with the
/// flat light brand no matter what's inside it — `Image(systemName:).foregroundStyle(...)`
/// doesn't even tint correctly inside an `NSMenu` item, which is WHY the color swatches
/// used to all render as identical black dots. This version keeps the compact footprint
/// (collapsed height stays the same as the pure chip-row layout) but renders every option
/// as real SwiftUI views inside this same window instead.
struct LauncherIdleView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var selfPreview: SelfPreviewController

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var displays: [DisplayInfo] = []

    private static let previewWidth: CGFloat = 272
    private static let previewHeight: CGFloat = 153
    private static let cameraOffRowHeight: CGFloat = 40
    static let outerPadding: CGFloat = 14
    private static let rowGap: CGFloat = 10

    var body: some View {
        VStack(spacing: Self.rowGap) {
            selfPreviewArea

            chipRow

            if let section = viewModel.expandedLauncherSection {
                AccordionCard {
                    sectionContent(for: section)
                }
                .transition(.opacity)
            }

            recordButton

            footerRow
        }
        .padding(Self.outerPadding)
        .onAppear {
            cameras = DeviceCatalog.cameras()
            microphones = DeviceCatalog.microphones()
            Task { await loadDisplays() }
        }
        .onChange(of: viewModel.cameraBackground) { _, newValue in
            selfPreview.setEffect(newValue)
        }
    }

    // MARK: - Record button

    private var recordButton: some View {
        Button {
            Task { await viewModel.startRecording() }
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.white)
                    .frame(width: 8, height: 8)
                Text("Записать")
                    .font(.system(size: 14, weight: .semibold))
                if isPreparing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CompactRecordButtonStyle())
        .disabled(isPreparing)
        .keyboardShortcut(.defaultAction)
        .help(isPreparing ? "Подготовка…" : "Записать")
        .accessibilityLabel(isPreparing ? "Подготовка…" : "Записать")
    }

    private var isPreparing: Bool {
        if case .preparing = viewModel.phase { return true }
        return false
    }

    // MARK: - Self preview

    @ViewBuilder
    private var selfPreviewArea: some View {
        if !viewModel.cameraEnabled {
            cameraOffRow
        } else {
            // The preview itself stays a neutral dark surface regardless of the panel's
            // light theme — it's showing live camera video, which needs its own dark
            // "screen" the way a viewfinder does, not a cream card. Only its chrome
            // (radius, border) follows the design system.
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(hex: "#111114"))
                .frame(width: Self.previewWidth, height: Self.previewHeight)
                .overlay {
                    if selfPreview.authorization == .denied {
                        cameraNoAccessPlaceholder
                    } else if let composited = selfPreview.compositedFrame {
                        // Virtual-background effect active — composited through the same
                        // `CameraEffectCompositor`/`PersonSegmentationLive` pipeline the
                        // live recording bubble uses (see `SelfPreviewController`), so what
                        // the user sees here is what actually gets recorded. Changing the
                        // effect's hex (or intensity) updates `viewModel.cameraBackground`,
                        // which `onChange` below forwards to `selfPreview.setEffect(_:)` —
                        // that call is a no-op only when the WHOLE effect (hex included, via
                        // `CameraBackgroundEffect`'s synthesized `Equatable`) is unchanged,
                        // so picking a different color always takes effect on the next frame.
                        Image(decorative: composited, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else if let session = selfPreview.captureSession {
                        SelfPreviewLayerView(session: session)
                    } else {
                        ProgressView()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.Launcher.line, lineWidth: 1)
                )
        }
    }

    /// Compact placeholder shown instead of the full 16:9 preview box when the camera is
    /// off — a huge empty rectangle with nothing in it read as broken/amateur.
    private var cameraOffRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "video.slash")
                .font(.system(size: 13))
                .foregroundStyle(Theme.Launcher.textMuted)
            Text("Камера выключена")
                .font(.system(size: 12))
                .foregroundStyle(Theme.Launcher.textMuted)
            Spacer()
            Button("Включить") {
                viewModel.cameraEnabled = true
            }
            .buttonStyle(.launcherSecondary)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: Self.cameraOffRowHeight)
        .background(Theme.Launcher.background)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous)
                .strokeBorder(Theme.Launcher.line, lineWidth: 1)
        )
    }

    private var cameraNoAccessPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "video.slash")
                .font(.system(size: 20))
                .foregroundStyle(.white.opacity(0.5))
            Text("Нет доступа к камере")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.7))
            Button("Открыть настройки") {
                PermissionsServiceLive().openSettings(for: .camera)
            }
            .buttonStyle(.launcherSecondary)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Chip row

    private var chipRow: some View {
        HStack(spacing: 6) {
            chip(for: .screen, icon: "display", title: screenChipTitle)
            chip(for: .camera, icon: viewModel.cameraEnabled ? "video" : "video.slash", title: nil)
            chip(for: .microphone, icon: viewModel.micEnabled ? "mic" : "mic.slash", title: nil)
        }
    }

    private func chip(for section: LauncherSettingsSection, icon: String, title: String?) -> some View {
        LauncherChip(icon: icon, title: title, state: chipState(for: section)) {
            toggleSection(section)
        }
    }

    /// A chip shows its "active" look (accent fill/icon) while its OWN section is expanded,
    /// regardless of the underlying toggle — that's the direct visual feedback for "this is
    /// the thing currently open". Otherwise camera/mic reflect their on/off state, and the
    /// screen chip (no on/off concept) stays neutral.
    private func chipState(for section: LauncherSettingsSection) -> LauncherChip.ChipState {
        if viewModel.expandedLauncherSection == section { return .on }
        switch section {
        case .screen: return .neutral
        case .camera: return viewModel.cameraEnabled ? .on : .off
        case .microphone: return viewModel.micEnabled ? .on : .off
        }
    }

    /// Toggles `section`'s accordion open/closed — tapping the already-open chip, or any
    /// OTHER chip, always leaves at most one section expanded at a time. Wrapped in the
    /// requested `withAnimation` so both the SwiftUI content AND (via `RecorderViewModel
    /// .expandedLauncherSection` being `@Published`) the hosting `NSPanel`'s re-measured
    /// height animate together — see `LauncherWindowController.resizeToFitContent`.
    private func toggleSection(_ section: LauncherSettingsSection) {
        withAnimation(.easeOut(duration: 0.16)) {
            viewModel.expandedLauncherSection = (viewModel.expandedLauncherSection == section) ? nil : section
        }
    }

    private var screenChipTitle: String {
        guard let selected = displays.first(where: { $0.displayID == viewModel.selectedDisplayID }) ?? displays.first else {
            return "Экран"
        }
        return Self.truncated(selected.name, to: 10)
    }

    // MARK: - Accordion section content

    @ViewBuilder
    private func sectionContent(for section: LauncherSettingsSection) -> some View {
        switch section {
        case .screen: screenSection
        case .camera: cameraSection
        case .microphone: microphoneSection
        }
    }

    private var screenSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if displays.isEmpty {
                Text("Нет дисплеев")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
            } else {
                ForEach(displays, id: \.displayID) { display in
                    AccordionRow(title: display.name, selected: display.displayID == viewModel.selectedDisplayID) {
                        viewModel.selectedDisplayID = display.displayID
                    }
                }
            }

            AccordionDivider()

            AccordionLabel("Качество")
            InlineSegmentedRow(items: QualityPreset.allCases.map { (value: $0, label: presetLabel($0)) },
                                selection: viewModel.preset) { preset in
                viewModel.preset = preset
            }

            AccordionDivider()

            AccordionSwitchRow(title: "Курсор", isOn: $viewModel.cursorEnabled)
        }
    }

    private var cameraSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            AccordionSwitchRow(title: "Камера", isOn: $viewModel.cameraEnabled)

            if !cameras.isEmpty {
                AccordionDivider()
                ForEach(cameras) { device in
                    AccordionRow(title: device.name, selected: device.id == viewModel.selectedCameraID) {
                        viewModel.selectedCameraID = device.id
                    }
                }
            }

            AccordionDivider()

            AccordionLabel("Фон")
            InlineSegmentedRow(items: Self.backgroundKindItems, selection: cameraBackgroundKind) { kind in
                applyBackgroundKind(kind)
            }

            switch cameraBackgroundKind {
            case .none: EmptyView()
            case .blur: blurIntensityRow
            case .color: colorSwatchRow
            }
        }
    }

    private var microphoneSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            AccordionSwitchRow(title: "Микрофон", isOn: $viewModel.micEnabled)

            if !microphones.isEmpty {
                AccordionDivider()
                ForEach(microphones) { device in
                    AccordionRow(title: device.name, selected: device.id == viewModel.selectedMicID) {
                        viewModel.selectedMicID = device.id
                    }
                }
            }
        }
    }

    // MARK: - Camera background (blur intensity / color swatches)

    private enum CameraBackgroundKind: Hashable { case none, blur, color }

    private static let backgroundKindItems: [(value: CameraBackgroundKind, label: String)] = [
        (.none, "Нет"), (.blur, "Размытие"), (.color, "Цвет")
    ]

    private var cameraBackgroundKind: CameraBackgroundKind {
        switch viewModel.cameraBackground {
        case .none: .none
        case .blur: .blur
        case .color: .color
        }
    }

    private func applyBackgroundKind(_ kind: CameraBackgroundKind) {
        switch kind {
        case .none: viewModel.setCameraBackground(nil)
        case .blur: viewModel.setCameraBackground(.blur(intensity: currentBlurIntensity))
        case .color: viewModel.setCameraBackground(.color(hex: currentColorHex))
        }
    }

    private var currentBlurIntensity: Double {
        if case .blur(let intensity) = viewModel.cameraBackground { return intensity }
        return 0.7
    }

    private var currentColorHex: String {
        if case .color(let hex) = viewModel.cameraBackground { return hex }
        return Self.cameraBackgroundColorPresets[0]
    }

    private var blurIntensityRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            AccordionLabel("Интенсивность")
            BrandSlider(value: Binding(
                get: { currentBlurIntensity },
                set: { viewModel.setCameraBackground(.blur(intensity: $0)) }
            ), range: 0.3...1.0)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }

    /// Real `Circle` swatches, each filled with the actual `Color` — replaces the old
    /// `NSMenu`-hosted "Цвет" submenu, where every row rendered as an identical black dot
    /// (`Image(systemName: "circle.fill").foregroundStyle(...)` doesn't tint inside an
    /// `NSMenu` item — confirmed root cause of "цвет всё так же себе нельзя настроить").
    /// A plain SwiftUI `Circle` here has no such limitation: the fill color always renders
    /// correctly, and tapping one calls `viewModel.setCameraBackground(.color(hex:))`
    /// directly — the SAME setter `RecorderViewModel` already logs (`FileLog`) and forwards
    /// to the live session, so the whole chain (tap → VM → `SelfPreviewController.setEffect`
    /// → next composited frame) is exercised end-to-end, not just the swatch's own repaint.
    private var colorSwatchRow: some View {
        HStack(spacing: 10) {
            ForEach(Self.cameraBackgroundColorPresets, id: \.self) { hex in
                let selected = currentColorHex.caseInsensitiveCompare(hex) == .orderedSame
                Button {
                    viewModel.setCameraBackground(.color(hex: hex))
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 26, height: 26)
                        .overlay(
                            Circle().stroke(selected ? Theme.Launcher.textPrimary : Theme.Launcher.line,
                                            lineWidth: selected ? 2 : 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private static let cameraBackgroundColorPresets = ["#191919", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"]

    // MARK: - Footer

    private var footerRow: some View {
        HStack {
            RecordingsMenuButton(viewModel: viewModel)
            Spacer()
            FooterLinkButton(title: "Выход", help: LauncherView.versionString) {
                NSApplication.shared.terminate(nil)
            }
        }
        .frame(height: 24)
    }

    // MARK: - Helpers

    private func loadDisplays() async {
        guard let resolved = try? await DisplayInfo.allDisplays() else { return }
        displays = resolved
        if viewModel.selectedDisplayID == nil {
            viewModel.selectedDisplayID = resolved.first?.displayID
        }
    }

    private func presetLabel(_ preset: QualityPreset) -> String {
        switch preset {
        case .p720: "720p"
        case .p1080: "1080p"
        case .p4k: "4K"
        case .native: "Как есть"
        }
    }

    private static func truncated(_ text: String, to maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        return String(text.prefix(maxLength)) + "…"
    }
}

// MARK: - Accordion chrome

/// White card wrapper for an expanded settings section — `#FFFFFF` fill, 14pt radius, 1px
/// `Theme.Launcher.line` border, 10pt padding. Sits directly below the chip row, inside the
/// SAME window (never a popover/`NSMenu`): a macOS popover drags its own system chrome
/// along with it and can clip against screen edges, which is exactly the "system menu"
/// look/feel this redesign moves away from. An in-window accordion is fully ours to style
/// and can never look like anything but part of this panel.
private struct AccordionCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            content()
        }
        .padding(10)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.Launcher.line, lineWidth: 1)
        )
    }
}

private struct AccordionLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(Theme.Launcher.textMuted)
            .padding(.horizontal, 8)
            .padding(.top, 2)
    }
}

private struct AccordionDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.Launcher.line)
            .frame(height: 1)
            .padding(.vertical, 2)
    }
}

/// One selectable row inside an accordion section (display/device list) — 30pt tall, 13pt
/// `#191919` label, hover fill `#FFE4EA` at 8pt radius, an accent checkmark on the right
/// when selected. No system control involved at all.
private struct AccordionRow: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.Launcher.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.Launcher.accent)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .frame(maxWidth: .infinity)
            .background(isHovering ? Theme.Launcher.accentSoft : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// A label + brand switch row inside an accordion section — the switch is the one system
/// control kept as-is (per spec: "NO system controls except the switch, which is already
/// brand-tinted").
private struct AccordionSwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Theme.Launcher.textPrimary)
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Theme.Launcher.accent)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
    }
}

/// Inline capsule-segment row (quality presets / camera-background kind) — selected segment
/// gets an accent fill + white text, unselected stays flat. Fully custom, no
/// `.pickerStyle(.segmented)` (which renders system blue).
private struct InlineSegmentedRow<Value: Hashable>: View {
    let items: [(value: Value, label: String)]
    let selection: Value
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.value) { item in
                let selected = item.value == selection
                Button {
                    onSelect(item.value)
                } label: {
                    Text(item.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? .white : Theme.Launcher.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(selected ? Theme.Launcher.accent : Theme.Launcher.background)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }
}

/// Fully custom brand slider (blur intensity) — the system `Slider` on macOS doesn't expose
/// enough styling to hit "track `#F7F3EE`, filled `#F43F5E`, knob white with a 1px line"
/// through modifiers alone. A `DragGesture` over a `GeometryReader`-sized track is small
/// enough to own directly.
private struct BrandSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    private let trackHeight: CGFloat = 4
    private let knobDiameter: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, knobDiameter)
            let fraction = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let knobX = knobDiameter / 2 + fraction * (width - knobDiameter)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.Launcher.background)
                    .frame(height: trackHeight)
                Capsule()
                    .fill(Theme.Launcher.accent)
                    .frame(width: max(knobDiameter / 2, knobX), height: trackHeight)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Theme.Launcher.line, lineWidth: 1))
                    .frame(width: knobDiameter, height: knobDiameter)
                    .offset(x: knobX - knobDiameter / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let clampedX = min(max(drag.location.x, 0), width)
                    let dragFraction = Double(clampedX / width)
                    value = range.lowerBound + dragFraction * (range.upperBound - range.lowerBound)
                }
            )
        }
        .frame(height: knobDiameter)
    }
}

// MARK: - Record button style

/// Compact accent record button — flat fill, no gradient/shadow, darkens to `accentPressed`
/// while held. Distinct from `LauncherPrimaryButtonStyle` (`Theme.swift`) because the
/// compact layout targets a smaller height/radius (42/14) than that shared style's
/// (46/`Theme.Launcher.Radius.control`).
private struct CompactRecordButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(height: 42)
            .background(configuration.isPressed ? Theme.Launcher.accentPressed : Theme.Launcher.accent)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(isEnabled ? 1 : 0.5)
    }
}

// MARK: - Chip

/// One compact "chip" toggle in the launcher's settings row — a pill-shaped `Button` (NOT a
/// `Menu`/`NSMenu` — see `AccordionCard`'s doc comment) that expands/collapses its own
/// in-app accordion section. `state` drives the chip's color scheme: `.on` (accent-tinted —
/// either an enabled toggle like camera/mic, or ANY chip whose section is currently open),
/// `.off` (muted, disabled toggle), `.neutral` (plain, no on/off concept — the screen chip
/// while collapsed).
private struct LauncherChip: View {
    enum ChipState { case on, off, neutral }

    let icon: String
    /// `nil` renders an icon-only chip (camera/microphone — deliberately compact, no room
    /// for a label at this chip width). Non-nil renders icon + truncated title (screen).
    let title: String?
    let state: ChipState
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                if let title {
                    Text(title)
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8))
            }
            .foregroundStyle(iconLabelColor)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(maxWidth: .infinity)
            .background(fillColor)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }

    private var fillColor: Color {
        switch state {
        case .on: Theme.Launcher.accentSoft
        case .off, .neutral: Theme.Launcher.background
        }
    }

    private var iconLabelColor: Color {
        switch state {
        case .on: Theme.Launcher.accent
        case .off: Theme.Launcher.textMuted
        case .neutral: Theme.Launcher.textPrimary
        }
    }

    private var borderColor: Color {
        if isHovering {
            return Color(red: 148.0 / 255, green: 163.0 / 255, blue: 184.0 / 255).opacity(0.35)
        }
        return Theme.Launcher.line
    }
}

/// Footer link ("Мои записи" / "Выход") — a real, readable button with a hover underline.
/// `help` renders as a tooltip (`.help(_:)`) — used to carry the app version on "Выход" now
/// that the always-visible header row (which used to show it) was removed entirely.
private struct FooterLinkButton: View {
    let title: String
    var help: String?
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Theme.Launcher.textMuted)
                .underline(isHovering)
                .padding(.horizontal, 6)
                .frame(height: 24)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help ?? "")
    }
}
