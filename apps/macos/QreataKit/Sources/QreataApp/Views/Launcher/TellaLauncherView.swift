import AppKit
import EditModel
import Recorder
import SwiftUI

/// Tella-style launcher recorder screen: the live camera preview fills the ENTIRE window
/// edge to edge (see `SelfPreviewController.compositedFrame` — a plain `CGImage`, never
/// an `AVCaptureVideoPreviewLayer` attached to the shared capture session). Overlaid on
/// the video: a top bar (decorative traffic-light dots, centered status text, an "…"
/// menu for quality/background/cursor settings), a big round record button, and a bottom
/// bar with three chips (microphone, camera, screen) that each open an in-app flat menu
/// (never `NSMenu`/a popover — see `FlatMenuOverlay`'s doc comment).
///
/// Replaces the old chip-row-plus-inline-accordion layout (`LauncherWindowController`
/// used to resize the panel to fit that content); the window is a fixed size now, so this
/// view always fills exactly `LauncherWindowController.contentWidth` ×
/// `LauncherWindowController.contentHeight`.
struct TellaLauncherView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var selfPreview: SelfPreviewController

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var displays: [DisplayInfo] = []
    @State private var openBottomMenu: LauncherSettingsSection?
    @State private var showAdvancedMenu = false

    var body: some View {
        ZStack {
            videoBackground

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
            }

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                recordButton
                    .padding(.bottom, 14)
                bottomBar
            }

            if let section = openBottomMenu {
                bottomMenuOverlay(for: section)
            }

            if showAdvancedMenu {
                advancedMenuOverlay
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: LauncherWindowController.cornerRadius, style: .continuous))
        .onAppear {
            cameras = DeviceCatalog.cameras()
            microphones = DeviceCatalog.microphones()
            Task { await loadDisplays() }
        }
        .onChange(of: viewModel.cameraBackground) { _, newValue in
            selfPreview.setEffect(newValue)
        }
    }

    // MARK: - Video background

    /// Fills the whole window — the live composited frame when available, a neutral dark
    /// placeholder otherwise (no camera selected/authorized, or still negotiating).
    @ViewBuilder
    private var videoBackground: some View {
        ZStack {
            Color(hex: "#111114")

            if !viewModel.cameraEnabled {
                placeholderIcon("video.slash", label: "Камера выключена")
            } else if selfPreview.authorization == .denied {
                placeholderIcon("video.slash", label: "Нет доступа к камере")
            } else if let frame = selfPreview.compositedFrame {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                placeholderIcon("video", label: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func placeholderIcon(_ systemName: String, label: String?) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 28))
                .foregroundStyle(.white.opacity(0.35))
            if let label {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            trafficLights
            Spacer(minLength: 4)
            Text(statusText)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
            Spacer(minLength: 4)
            advancedMenuButton
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .frame(height: 40, alignment: .top)
    }

    /// Decorative traffic-light cluster matching Tella's window chrome — the panel's real
    /// AppKit traffic-light buttons are hidden (`LauncherWindowController`, a borderless
    /// panel has no titlebar to show them in), so this is drawn UI, not the real controls.
    /// The red dot alone is wired to something real (hide the launcher — the same effect
    /// as clicking the status-bar icon again) so it isn't a dead button; the other two are
    /// purely decorative, matching the reference screenshot's look.
    private var trafficLights: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color(hex: "#FF5F57"))
                .frame(width: 10, height: 10)
                .onTapGesture { NSApp.keyWindow?.orderOut(nil) }
            Circle().fill(Color(hex: "#FEBC2E")).frame(width: 10, height: 10)
            Circle().fill(Color(hex: "#28C840")).frame(width: 10, height: 10)
        }
    }

    private var statusText: String {
        switch viewModel.phase {
        case .idle: "Готово к записи"
        case .preparing: "Подготовка…"
        case .recording: "Запись…"
        case .error: "Ошибка"
        }
    }

    private var advancedMenuButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                openBottomMenu = nil
                showAdvancedMenu.toggle()
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color.black.opacity(0.28))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Record button

    private var recordButton: some View {
        Button {
            Task { await viewModel.startRecording() }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 3)
                    .frame(width: 64, height: 64)
                Circle()
                    .fill(Theme.Launcher.accent)
                    .frame(width: 54, height: 54)
                if isPreparing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isPreparing)
        .keyboardShortcut(.defaultAction)
        .help(isPreparing ? "Подготовка…" : "Записать")
        .accessibilityLabel(isPreparing ? "Подготовка…" : "Записать")
    }

    private var isPreparing: Bool {
        if case .preparing = viewModel.phase { return true }
        return false
    }

    // MARK: - Bottom bar

    /// Subtle dark scrim strip (for legibility over bright video) holding the three
    /// picker chips side by side, matching the reference layout.
    private var bottomBar: some View {
        HStack(spacing: 6) {
            bottomBarItem(for: .microphone,
                          icon: viewModel.micEnabled ? "mic.fill" : "mic.slash.fill",
                          title: "Микрофон \(microphoneChipTitle)")
            bottomBarItem(for: .camera,
                          icon: viewModel.cameraEnabled ? "video.fill" : "video.slash.fill",
                          title: cameraChipTitle)
            bottomBarItem(for: .screen,
                          icon: "display",
                          title: "Экран \(screenChipTitle)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(
            LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.55)],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    private func bottomBarItem(for section: LauncherSettingsSection, icon: String, title: String) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                showAdvancedMenu = false
                openBottomMenu = (openBottomMenu == section) ? nil : section
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                Text(LauncherLabelTruncation.truncated(title, to: 11))
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .frame(maxWidth: .infinity)
            .background(openBottomMenu == section ? Color.white.opacity(0.28) : Color.white.opacity(0.14))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var microphoneChipTitle: String {
        guard viewModel.micEnabled else { return "выкл" }
        guard let selected = microphones.first(where: { $0.id == viewModel.selectedMicID }) ?? microphones.first else {
            return ""
        }
        return selected.name
    }

    private var cameraChipTitle: String {
        guard viewModel.cameraEnabled else { return "Камера выкл" }
        guard let selected = cameras.first(where: { $0.id == viewModel.selectedCameraID }) ?? cameras.first else {
            return "HD-камера"
        }
        return selected.name
    }

    private var screenChipTitle: String {
        guard let selected = displays.first(where: { $0.displayID == viewModel.selectedDisplayID }) ?? displays.first else {
            return "выкл"
        }
        return "вкл — \(selected.name)"
    }

    // MARK: - Bottom-bar flat menus (in-app, never NSMenu)

    @ViewBuilder
    private func bottomMenuOverlay(for section: LauncherSettingsSection) -> some View {
        FlatMenuOverlay(onDismiss: { openBottomMenu = nil }) {
            switch section {
            case .microphone: microphoneMenuContent
            case .camera: cameraMenuContent
            case .screen: screenMenuContent
            }
        }
    }

    private var microphoneMenuContent: some View {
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

    private var cameraMenuContent: some View {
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
        }
    }

    private var screenMenuContent: some View {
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
        }
    }

    // MARK: - Advanced ("…") menu: quality, cursor, camera background

    private var advancedMenuOverlay: some View {
        FlatMenuOverlay(onDismiss: { showAdvancedMenu = false }, alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 4) {
                AccordionLabel("Качество")
                InlineSegmentedRow(items: QualityPreset.allCases.map { (value: $0, label: presetLabel($0)) },
                                    selection: viewModel.preset) { preset in
                    viewModel.preset = preset
                }

                AccordionDivider()

                AccordionSwitchRow(title: "Курсор", isOn: $viewModel.cursorEnabled)

                AccordionDivider()

                AccordionLabel("Фон камеры")
                InlineSegmentedRow(items: Self.backgroundKindItems, selection: cameraBackgroundKind) { kind in
                    applyBackgroundKind(kind)
                }

                switch cameraBackgroundKind {
                case .none: EmptyView()
                case .blur: blurIntensityRow
                case .color: colorSwatchRow
                }

                AccordionDivider()

                HStack {
                    RecordingsMenuButton(viewModel: viewModel)
                    Spacer()
                    FooterLinkButton(title: "Выход", help: LauncherView.versionString) {
                        NSApplication.shared.terminate(nil)
                    }
                }
                .frame(height: 24)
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
}

// MARK: - Flat in-app menu chrome

/// White flat card floated above the video, positioned near the item that opened it — the
/// full-bleed-video counterpart of the old `AccordionCard` (see its removed doc comment):
/// still deliberately NOT an `NSMenu`/popover, for the same reason (system chrome/
/// selection-highlight clashing with the flat brand). Dismissed by an invisible full-size
/// tap-catcher behind the card.
private struct FlatMenuOverlay<Content: View>: View {
    var onDismiss: () -> Void
    var alignment: Alignment = .bottom
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: alignment) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)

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
            .frame(maxWidth: 220)
            .padding(alignment == .topTrailing ? .top : .bottom, alignment == .topTrailing ? 44 : 74)
            .padding(.horizontal, 12)
        }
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

/// One selectable row inside a flat menu (display/device list) — 30pt tall, 13pt `#191919`
/// label, hover fill `#FFE4EA` at 8pt radius, an accent checkmark on the right when
/// selected. No system control involved at all.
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

/// A label + brand switch row inside a flat menu — the switch is the one system control
/// kept as-is (per spec: "NO system controls except the switch, which is already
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

/// Footer link ("Мои записи" / "Выход") — a real, readable button with a hover underline.
/// `help` renders as a tooltip (`.help(_:)`) — carries the app version on "Выход".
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
