import AppKit
import EditModel
import Recorder
import SwiftUI

/// Tella-style launcher recorder screen: the live camera preview fills the ENTIRE window
/// edge to edge (see `SelfPreviewController.compositedFrame` — a plain `CGImage`, never
/// an `AVCaptureVideoPreviewLayer` attached to the shared capture session). Overlaid on
/// the video: a top bar (decorative traffic-light dots, centered status text, an "…" menu
/// for quality only — see that menu's own doc comment for why background/cursor were
/// removed from it), a self-view shape/size chip row (`selfViewControls`), a big round
/// record button, and a bottom bar with three chips (microphone, camera, screen) that each
/// open an in-app flat menu (never `NSMenu`/a popover — see `FlatMenuOverlay`'s doc comment).
///
/// Replaces the old chip-row-plus-inline-accordion layout. The window's content size is
/// driven by `LauncherSelfViewGeometry.resolve(shape:size:)` (see `selfViewGeometry`
/// below) — this view always fills that exactly, edge to edge.
struct TellaLauncherView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var selfPreview: SelfPreviewController

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var displays: [DisplayInfo] = []
    @State private var openBottomMenu: LauncherSettingsSection?
    @State private var showAdvancedMenu = false

    private var selfViewGeometry: LauncherSelfViewGeometry {
        LauncherSelfViewGeometry.resolve(shape: viewModel.launcherShape, size: viewModel.launcherSize)
    }

    var body: some View {
        ZStack {
            videoBackground

            // One column, not two overlaid stacks: with both ends anchored in a ZStack the
            // record button could collide with the chip rows on short (small-circle)
            // windows; a single VStack makes overlap geometrically impossible.
            VStack(spacing: 0) {
                topBar
                selfViewControls
                    .padding(.top, 8)
                Spacer(minLength: 12)
                recordButton
                    .padding(.bottom, 14)
                bottomBar
            }
            .padding(.horizontal, selfViewGeometry.controlHorizontalInset)
            .padding(.vertical, selfViewGeometry.controlVerticalInset)

            if let section = openBottomMenu {
                bottomMenuOverlay(for: section)
            }

            if showAdvancedMenu {
                advancedMenuOverlay
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: selfViewGeometry.cornerRadius, style: .continuous))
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

    // MARK: - Self-view shape/size controls

    /// Compact chip row overlaid on the video, directly under the top bar — drives BOTH
    /// this window's own geometry (`LauncherWindowController` observes
    /// `viewModel.launcherShape`/`launcherSize` and resizes+re-masks the panel — see that
    /// type's doc comment) and, via `LauncherSelfViewShape.cameraShape`, the recorded
    /// project's initial camera-layer shape (`RecorderViewModel.startRecording()`). Kept to
    /// two short rows so it never overflows even at the narrowest (`.circle`/`.small`,
    /// 260pt) window width.
    private var selfViewControls: some View {
        VStack(spacing: 4) {
            selfViewChipRow(items: LauncherSelfViewShape.allCases.map { (value: $0, label: $0.label) },
                             selection: viewModel.launcherShape) { viewModel.launcherShape = $0 }
            selfViewChipRow(items: LauncherSelfViewSize.allCases.map { (value: $0, label: $0.label) },
                             selection: viewModel.launcherSize) { viewModel.launcherSize = $0 }
        }
        .padding(.horizontal, 12)
    }

    private func selfViewChipRow<Value: Hashable>(items: [(value: Value, label: String)],
                                                    selection: Value,
                                                    onSelect: @escaping (Value) -> Void) -> some View {
        HStack(spacing: 3) {
            ForEach(items, id: \.value) { item in
                let selected = item.value == selection
                Button {
                    onSelect(item.value)
                } label: {
                    Text(item.label)
                        .font(.system(size: 9.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .frame(maxWidth: .infinity)
                        .background(selected ? Color.white.opacity(0.32) : Color.white.opacity(0.12))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.black.opacity(0.22))
        .clipShape(Capsule())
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

    // MARK: - Advanced ("…") menu: quality only
    //
    // Camera background (Фон камеры) and cursor (Курсор) used to live here too, duplicating
    // the editor's own "Камера"/"Курсор" panels (`CameraSection`, `CursorSection`) — direct
    // user feedback: "у нас странное дублирование происходит которое ни к чему". Removed;
    // those stay editor-only, authoritative after recording. Quality stays — it's the ONLY
    // place in the app it's configurable (checked: not duplicated in the editor or export).
    // Self-view shape/size moved OUT of this menu entirely into always-visible chips
    // (`selfViewControls`) — same feedback: the old "…" panel couldn't be closed or shrunk,
    // so nothing load-bearing should hide inside it. This menu itself is still fully
    // closable: outside-tap (`FlatMenuOverlay`'s tap-catcher) AND the explicit × below.

    private var advancedMenuOverlay: some View {
        FlatMenuOverlay(onDismiss: { showAdvancedMenu = false }, alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    AccordionLabel("Качество")
                    Spacer()
                    closeAdvancedMenuButton
                }
                InlineSegmentedRow(items: QualityPreset.allCases.map { (value: $0, label: presetLabel($0)) },
                                    selection: viewModel.preset) { preset in
                    viewModel.preset = preset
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

    /// Explicit close affordance for the "…" menu — direct user feedback: "нельзя закрыть".
    /// Outside-tap already dismisses it (`FlatMenuOverlay`'s tap-catcher), but this makes
    /// closing discoverable without relying on that.
    private var closeAdvancedMenuButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) { showAdvancedMenu = false }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.Launcher.textMuted)
                .frame(width: 18, height: 18)
                .background(Theme.Launcher.background)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Закрыть")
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
