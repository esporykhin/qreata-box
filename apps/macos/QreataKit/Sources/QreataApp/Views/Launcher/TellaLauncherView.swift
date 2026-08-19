import AppKit
import EditModel
import Recorder
import SwiftUI

/// Compact recorder launcher. A bounded live preview reacts immediately to camera-bubble
/// shape, size, and background choices; recording and device controls stay in a predictable
/// bottom dock instead of floating over an oversized full-window camera image.
struct TellaLauncherView: View {
    private static let backgroundColors = ["#191919", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"]

    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var selfPreview: SelfPreviewController
    let onClose: () -> Void

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var displays: [DisplayInfo] = []
    @State private var openBottomMenu: LauncherSettingsSection?
    @State private var showAdvancedMenu = false
    @State private var countdownRemaining: Int?
    @State private var countdownTask: Task<Void, Never>?
    let onShowLibrary: () -> Void

    var body: some View {
        ZStack {
            Color(hex: "#151517")

            VStack(spacing: 8) {
                topBar
                previewStage
                selfViewControls
                Spacer(minLength: 0)
                bottomBar
            }
            .padding(.horizontal, LauncherWindowLayout.contentHorizontalInset)
            .padding(.vertical, LauncherWindowLayout.contentVerticalInset)
            .frame(width: LauncherWindowLayout.contentSize.width,
                   height: LauncherWindowLayout.contentSize.height)

            if let section = openBottomMenu {
                bottomMenuOverlay(for: section)
            }

            if showAdvancedMenu {
                advancedMenuOverlay
            }

            if let countdownRemaining {
                countdownOverlay(remaining: countdownRemaining)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            cameras = DeviceCatalog.cameras()
            microphones = DeviceCatalog.microphones()
            selfPreview.setEffect(viewModel.cameraBackground)
            Task { await loadDisplays() }
        }
        .onChange(of: viewModel.cameraBackground) { _, newValue in
            selfPreview.setEffect(newValue)
        }
        .onChange(of: viewModel.phase) { _, _ in
            cancelCountdown()
        }
        .onExitCommand(perform: handleExitCommand)
    }

    // MARK: - Reactive camera preview

    private var previewSize: CGSize {
        LauncherWindowLayout.previewSize(shape: viewModel.launcherShape, size: viewModel.launcherSize)
    }

    private var previewStage: some View {
        ZStack {
            previewBackdrop

            previewContent
                .frame(width: previewSize.width, height: previewSize.height)
                .clipShape(previewShape)
                .overlay(previewShape.stroke(Color.white.opacity(0.72), lineWidth: 2))
                .shadow(color: .black.opacity(0.32), radius: 12, y: 6)
                .animation(.easeInOut(duration: 0.18), value: viewModel.launcherShape)
                .animation(.easeInOut(duration: 0.18), value: viewModel.launcherSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(height: LauncherWindowLayout.previewStageHeight)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var previewBackdrop: some View {
        if let frame = selfPreview.compositedFrame {
            Image(decorative: frame, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .blur(radius: 16)
                .scaleEffect(1.12)
                .overlay(Color.black.opacity(0.46))
        } else {
            Color(hex: "#242428")
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        if !viewModel.cameraEnabled {
            Color(hex: "#242428")
                .overlay(placeholderIcon("video.slash", label: "Камера выключена"))
        } else if !viewModel.cameraPreviewEnabled {
            Color(hex: "#242428")
                .overlay {
                    Button("Включить превью") {
                        viewModel.cameraPreviewEnabled = true
                    }
                    .buttonStyle(.launcherSecondary)
                }
        } else if selfPreview.authorization == .denied {
            Color(hex: "#242428")
                .overlay(placeholderIcon("video.slash", label: "Нет доступа"))
        } else if let frame = selfPreview.compositedFrame {
            Image(decorative: frame, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Color(hex: "#242428")
                .overlay(ProgressView().controlSize(.small).tint(.white))
        }
    }

    private var previewShape: AnyShape {
        switch viewModel.launcherShape {
        case .circle:
            AnyShape(Circle())
        case .square:
            AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        case .rectangle:
            AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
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
        HStack(spacing: 10) {
            closeLauncherButton
            VStack(alignment: .leading, spacing: 1) {
                Text("Qreata")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(statusText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            advancedMenuButton
        }
        .frame(height: 34)
    }

    private var closeLauncherButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.black.opacity(0.30))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Закрыть окно")
        .accessibilityLabel("Закрыть окно")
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
                .frame(width: 32, height: 32)
                .background(Color.black.opacity(0.28))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Дополнительные настройки")
        .accessibilityLabel("Дополнительные настройки")
    }

    // MARK: - Self-view shape/size controls

    /// These controls configure the recording-time camera bubble and the editor's initial
    /// camera layer. They deliberately do not affect the launcher window's dimensions.
    private var selfViewControls: some View {
        VStack(spacing: 8) {
            labeledSegmentedRow(title: "Форма",
                                items: LauncherSelfViewShape.allCases.map { (value: $0, label: $0.label) },
                                selection: viewModel.launcherShape) { viewModel.launcherShape = $0 }
            labeledSegmentedRow(title: "Размер",
                                items: LauncherSelfViewSize.allCases.map { (value: $0, label: $0.label) },
                                selection: viewModel.launcherSize) { viewModel.launcherSize = $0 }
        }
        .padding(LauncherWindowLayout.selfViewPanelPadding)
        .background(Color.black.opacity(0.30))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func labeledSegmentedRow<Value: Hashable>(title: String,
                                                       items: [(value: Value, label: String)],
                                                       selection: Value,
                                                       onSelect: @escaping (Value) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.74))
            selfViewChipRow(items: items, selection: selection, onSelect: onSelect)
        }
    }

    private func selfViewChipRow<Value: Hashable>(items: [(value: Value, label: String)],
                                                    selection: Value,
                                                    onSelect: @escaping (Value) -> Void) -> some View {
        let availableWidth = LauncherWindowLayout.contentWidth
            - LauncherWindowLayout.selfViewPanelPadding * 2
        let itemWidth = LauncherWindowLayout.equalItemWidth(
            totalWidth: availableWidth,
            itemCount: items.count,
            spacing: LauncherWindowLayout.controlSpacing
        )

        return HStack(spacing: LauncherWindowLayout.controlSpacing) {
            ForEach(items, id: \.value) { item in
                let selected = item.value == selection
                Button {
                    onSelect(item.value)
                } label: {
                    Text(item.label)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.white)
                        .frame(width: itemWidth, height: 26)
                        .background(selected ? Color.white.opacity(0.32) : Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 26)
    }

    // MARK: - Record button

    private var recordButton: some View {
        Button {
            beginRecordingWithCountdown()
        } label: {
            ZStack {
                Circle()
                    .fill(Color.white)
                    .frame(width: 46, height: 46)
                Circle()
                    .fill(Theme.Launcher.accent)
                    .frame(width: 38, height: 38)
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

    private var bottomBar: some View {
        HStack(spacing: LauncherWindowLayout.bottomControlSpacing) {
            bottomBarItem(for: .microphone,
                          icon: viewModel.micEnabled ? "mic.fill" : "mic.slash.fill",
                          title: "Микрофон",
                          detail: microphoneChipTitle)
            bottomBarItem(for: .camera,
                          icon: viewModel.cameraEnabled ? "video.fill" : "video.slash.fill",
                          title: "Камера",
                          detail: cameraChipTitle)
            bottomBarItem(for: .screen,
                          icon: "display",
                          title: "Экран",
                          detail: screenChipTitle)
            bottomBarItem(for: .background,
                          icon: "person.crop.rectangle",
                          title: "Фон",
                          detail: backgroundChipTitle)
            Spacer(minLength: 4)
            recordButton
        }
        .frame(height: 48)
    }

    private func bottomBarItem(for section: LauncherSettingsSection,
                               icon: String,
                               title: String,
                               detail: String) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                showAdvancedMenu = false
                openBottomMenu = (openBottomMenu == section) ? nil : section
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(width: 54, height: 42)
            .background(openBottomMenu == section ? Color.white.opacity(0.25) : Color.white.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(detail.isEmpty ? title : "\(title): \(detail)")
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

    private var backgroundChipTitle: String {
        switch viewModel.cameraBackground {
        case nil: "Без замены"
        case .blur: "Размытие"
        case .color: "Цвет"
        }
    }

    // MARK: - Bottom-bar flat menus (in-app, never NSMenu)

    @ViewBuilder
    private func bottomMenuOverlay(for section: LauncherSettingsSection) -> some View {
        FlatMenuOverlay(onDismiss: { openBottomMenu = nil }) {
            switch section {
            case .microphone: microphoneMenuContent
            case .camera: cameraMenuContent
            case .screen: screenMenuContent
            case .background: backgroundMenuContent
            }
        }
    }

    private var microphoneMenuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            OverlayHeader(title: "Микрофон", onDismiss: { openBottomMenu = nil })
            AccordionSwitchRow(title: "Микрофон", isOn: $viewModel.micEnabled)
            if !microphones.isEmpty {
                AccordionDivider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(microphones) { device in
                            AccordionRow(title: device.name, selected: device.id == viewModel.selectedMicID) {
                                viewModel.selectedMicID = device.id
                                openBottomMenu = nil
                            }
                        }
                    }
                }
                .frame(height: LauncherWindowLayout.deviceListHeight(itemCount: microphones.count))
            }
        }
    }

    private var cameraMenuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            OverlayHeader(title: "Камера", onDismiss: { openBottomMenu = nil })
            AccordionSwitchRow(title: "Камера", isOn: $viewModel.cameraEnabled)
            AccordionSwitchRow(title: "Превью", isOn: $viewModel.cameraPreviewEnabled)
            if !cameras.isEmpty {
                AccordionDivider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(cameras) { device in
                            AccordionRow(title: device.name, selected: device.id == viewModel.selectedCameraID) {
                                viewModel.selectedCameraID = device.id
                                openBottomMenu = nil
                            }
                        }
                    }
                }
                .frame(height: LauncherWindowLayout.deviceListHeight(itemCount: cameras.count))
            }
        }
    }

    private var screenMenuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            OverlayHeader(title: "Экран", onDismiss: { openBottomMenu = nil })
            if displays.isEmpty {
                Text("Нет дисплеев")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(displays, id: \.displayID) { display in
                            AccordionRow(title: display.name, selected: display.displayID == viewModel.selectedDisplayID) {
                                viewModel.selectedDisplayID = display.displayID
                                openBottomMenu = nil
                            }
                        }
                    }
                }
                .frame(height: LauncherWindowLayout.deviceListHeight(itemCount: displays.count))
            }
        }
    }

    private var backgroundMenuContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            OverlayHeader(title: "Фон камеры", onDismiss: { openBottomMenu = nil })
            AccordionRow(title: "Без замены", selected: viewModel.cameraBackground == nil) {
                viewModel.setCameraBackground(nil)
            }
            AccordionRow(title: "Размытие", selected: isBlurBackground) {
                viewModel.setCameraBackground(.blur(intensity: 0.7))
            }
            AccordionDivider()
            Text("Цвет")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.Launcher.textMuted)
                .padding(.horizontal, 8)
            HStack(spacing: 12) {
                ForEach(Self.backgroundColors, id: \.self) { hex in
                    backgroundSwatch(hex)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
    }

    private var isBlurBackground: Bool {
        if case .blur = viewModel.cameraBackground { return true }
        return false
    }

    private func backgroundSwatch(_ hex: String) -> some View {
        let selected: Bool = {
            if case .color(let current) = viewModel.cameraBackground {
                return current.caseInsensitiveCompare(hex) == .orderedSame
            }
            return false
        }()

        return Button {
            viewModel.setCameraBackground(.color(hex: hex))
        } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 30, height: 30)
                .overlay(
                    Circle().stroke(selected ? Theme.Launcher.accent : Theme.Launcher.line,
                                    lineWidth: selected ? 3 : 1)
                )
        }
        .buttonStyle(.plain)
        .help(hex)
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
        FlatMenuOverlay(onDismiss: { showAdvancedMenu = false }) {
            VStack(alignment: .leading, spacing: 4) {
                OverlayHeader(title: "Качество", onDismiss: { showAdvancedMenu = false })
                InlineSegmentedRow(items: QualityPreset.allCases.map { (value: $0, label: presetLabel($0)) },
                                    selection: viewModel.preset) { preset in
                    viewModel.preset = preset
                }

                AccordionDivider()

                HStack {
                    RecordingsMenuButton(viewModel: viewModel, onShowLibrary: onShowLibrary)
                    Spacer()
                    FooterLinkButton(title: "Выход", help: LauncherView.versionString) {
                        NSApplication.shared.terminate(nil)
                    }
                }
                .frame(height: 24)
            }
        }
    }

    // MARK: - Recording countdown

    /// Reads the configured countdown length fresh on every press (rather than caching it
    /// in `@State`) so a change made in Settings takes effect on the very next recording.
    /// `0` skips the overlay entirely and keeps the pre-countdown start path unchanged.
    private func beginRecordingWithCountdown() {
        let ticks = CountdownPolicy.ticks(forSeconds: AppSettings().countdownSeconds)
        guard let first = ticks.first else {
            Task { await viewModel.startRecording() }
            return
        }
        countdownRemaining = first
        countdownTask = Task {
            for tick in ticks.dropFirst() {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                countdownRemaining = tick
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            countdownRemaining = nil
            await viewModel.startRecording()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownRemaining = nil
    }

    private func countdownOverlay(remaining: Int) -> some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Text("\(remaining)")
                    .font(.system(size: 96, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)

                Button("Отмена", action: cancelCountdown)
                    .buttonStyle(.launcherSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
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

    private func handleExitCommand() {
        if countdownRemaining != nil {
            cancelCountdown()
        } else if openBottomMenu != nil {
            openBottomMenu = nil
        } else if showAdvancedMenu {
            showAdvancedMenu = false
        } else {
            onClose()
        }
    }
}

// MARK: - Flat in-app menu chrome

/// A bounded modal card above the full-bleed video. It leaves a visible backdrop for
/// outside-click dismissal, handles Escape, and never extends past launcher bounds.
private struct FlatMenuOverlay<Content: View>: View {
    var onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let maximumSize = LauncherWindowLayout.overlayMaximumSize(in: proxy.size)

            ZStack {
                Color.black.opacity(0.36)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onDismiss)

                VStack(alignment: .leading, spacing: 4) {
                    content()
                }
                .padding(12)
                .frame(width: maximumSize.width, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.Launcher.line, lineWidth: 1)
                )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

private struct OverlayHeader: View {
    let title: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.Launcher.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .frame(width: 28, height: 28)
                    .background(Theme.Launcher.background)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Закрыть")
            .accessibilityLabel("Закрыть")
        }
        .frame(height: 28)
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
            .frame(height: LauncherWindowLayout.deviceRowHeight)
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
        .frame(height: LauncherWindowLayout.deviceRowHeight)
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
