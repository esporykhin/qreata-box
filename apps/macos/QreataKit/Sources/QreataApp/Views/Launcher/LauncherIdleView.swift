import AppKit
import EditModel
import Recorder
import SwiftUI

/// The idle-state content of the Loom-style launcher panel (`LauncherView`): a live
/// self-preview (raw camera, or composited through the chosen virtual background — see
/// `SelfPreviewController`), a full-width "Записать" button, and a single row of three
/// compact "chip" menu buttons (screen/quality/cursor, camera, microphone) that replace what
/// used to be four separate labelled section cards. Visuals follow `Theme.Launcher` — the
/// flat/light design system mirrored from `apps/web/app/globals.css` (cream background,
/// solid white cards, flat accent fills, no gradients).
///
/// DELIBERATELY COMPACT: the panel used to grow tall enough to run off the bottom of the
/// screen (four stacked section cards, each with its own padding) — direct user feedback on
/// a live build ("занимает всё место на экране"). This view now targets a fixed, small
/// footprint (window ≈300×330, see `LauncherWindowController.contentWidth` and the height
/// this view's content naturally reaches) with NO internal scrolling: every setting that
/// isn't "always visible" (device pickers, quality, camera background, cursor toggle) moved
/// into one of the three chips' own menu instead of getting its own always-visible row.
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
                        // the user sees here is what actually gets recorded.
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

    // MARK: - Chip row (replaces the four section cards)

    private var chipRow: some View {
        HStack(spacing: 6) {
            screenChip
            cameraChip
            microphoneChip
        }
    }

    private var screenChip: some View {
        LauncherChip(icon: "display", title: screenChipTitle, state: .neutral) {
            if displays.isEmpty {
                Text("Нет дисплеев")
            } else {
                ForEach(displays, id: \.displayID) { display in
                    checkmarkButton(display.name, selected: display.displayID == viewModel.selectedDisplayID) {
                        viewModel.selectedDisplayID = display.displayID
                    }
                }
            }

            Divider()

            Menu("Качество") {
                ForEach(QualityPreset.allCases, id: \.self) { preset in
                    checkmarkButton(presetLabel(preset), selected: preset == viewModel.preset) {
                        viewModel.preset = preset
                    }
                }
            }

            Toggle("Курсор", isOn: $viewModel.cursorEnabled)
        }
    }

    private var screenChipTitle: String {
        guard let selected = displays.first(where: { $0.displayID == viewModel.selectedDisplayID }) ?? displays.first else {
            return "Экран"
        }
        return Self.truncated(selected.name, to: 10)
    }

    private var cameraChip: some View {
        LauncherChip(icon: viewModel.cameraEnabled ? "video" : "video.slash",
                     title: nil,
                     state: viewModel.cameraEnabled ? .on : .off) {
            Toggle("Камера", isOn: $viewModel.cameraEnabled)

            if !cameras.isEmpty {
                Divider()
                ForEach(cameras) { device in
                    checkmarkButton(device.name, selected: device.id == viewModel.selectedCameraID) {
                        viewModel.selectedCameraID = device.id
                    }
                }
            }

            Divider()

            Menu("Фон") {
                checkmarkButton("Нет", selected: viewModel.cameraBackground == nil) {
                    viewModel.cameraBackground = nil
                }

                Menu("Размытие") {
                    ForEach(Self.blurPresets, id: \.label) { presetItem in
                        checkmarkButton(presetItem.label, selected: isCurrentBlur(presetItem.intensity)) {
                            viewModel.cameraBackground = .blur(intensity: presetItem.intensity)
                        }
                    }
                }

                Menu("Цвет") {
                    ForEach(Self.cameraBackgroundColorPresets, id: \.hex) { colorItem in
                        colorMenuButton(colorItem)
                    }
                }
            }
        }
    }

    private var microphoneChip: some View {
        LauncherChip(icon: viewModel.micEnabled ? "mic" : "mic.slash",
                     title: nil,
                     state: viewModel.micEnabled ? .on : .off) {
            Toggle("Микрофон", isOn: $viewModel.micEnabled)

            if !microphones.isEmpty {
                Divider()
                ForEach(microphones) { device in
                    checkmarkButton(device.name, selected: device.id == viewModel.selectedMicID) {
                        viewModel.selectedMicID = device.id
                    }
                }
            }
        }
    }

    // MARK: - Menu item helpers

    private func checkmarkButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    /// A "Цвет" submenu row: a colored `circle.fill` glyph (menu items can't render an
    /// actual swatch view) plus the color's Russian name, with a checkmark on whichever hex
    /// is currently active. Selecting one applies `.color(hex:)` immediately — this is the
    /// single write path for camera-background color, replacing the old tappable-swatch row
    /// (reported broken: "почему-то нельзя выбрать другой цвет фона").
    private func colorMenuButton(_ item: (name: String, hex: String)) -> some View {
        let selected = isCurrentColor(item.hex)
        return Button {
            viewModel.cameraBackground = .color(hex: item.hex)
        } label: {
            HStack {
                Image(systemName: "circle.fill")
                    .foregroundStyle(Color(hex: item.hex))
                Text(item.name)
                if selected {
                    Image(systemName: "checkmark")
                }
            }
        }
    }

    private func isCurrentBlur(_ intensity: Double) -> Bool {
        if case .blur(let current) = viewModel.cameraBackground { return current == intensity }
        return false
    }

    private func isCurrentColor(_ hex: String) -> Bool {
        if case .color(let current) = viewModel.cameraBackground {
            return current.caseInsensitiveCompare(hex) == .orderedSame
        }
        return false
    }

    // MARK: - Footer

    private var footerRow: some View {
        HStack {
            RecordingsMenuButton(viewModel: viewModel)
            Spacer()
            FooterLinkButton(title: "Выход") {
                NSApplication.shared.terminate(nil)
            }
        }
        .frame(height: 24)
    }

    // MARK: - Static presets

    private static let blurPresets: [(label: String, intensity: Double)] = [
        ("Слабое", 0.4),
        ("Среднее", 0.7),
        ("Сильное", 1.0)
    ]

    private static let cameraBackgroundColorPresets: [(name: String, hex: String)] = [
        ("Чёрный", "#191919"),
        ("Тёмно-синий", "#0F172A"),
        ("Розовый", "#F43F5E"),
        ("Белый", "#FFFFFF"),
        ("Серо-синий", "#1E293B")
    ]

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

/// One compact "chip" control in the launcher's settings row — a pill-shaped `Menu` button
/// that replaces what used to be a whole labelled section card. `state` drives the chip's
/// color scheme: `.on` (accent-tinted, for an enabled toggle like camera/mic), `.off`
/// (muted, for a disabled toggle), `.neutral` (plain, for chips with no on/off concept, e.g.
/// the screen chip). Chevron is always drawn on the trailing edge, never the leading one —
/// `.menuIndicator(.hidden)` suppresses SwiftUI's own (leading-rendering-prone) indicator so
/// this hand-drawn one is the only one that shows.
private struct LauncherChip<MenuContent: View>: View {
    enum ChipState { case on, off, neutral }

    let icon: String
    /// `nil` renders an icon-only chip (camera/microphone — deliberately compact, no room
    /// for a label at this chip width). Non-nil renders icon + truncated title (screen).
    let title: String?
    let state: ChipState
    @ViewBuilder let menuContent: () -> MenuContent

    @State private var isHovering = false

    var body: some View {
        Menu {
            menuContent()
        } label: {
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
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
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
private struct FooterLinkButton: View {
    let title: String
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
    }
}
