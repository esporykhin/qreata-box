import AppKit
import EditModel
import Recorder
import SwiftUI

/// The idle-state content of the Loom-style launcher panel (`LauncherView`): a live
/// self-preview (raw camera, or composited through the chosen virtual background — see
/// `SelfPreviewController`), a full-width "Записать" button, four labelled setting groups
/// ("ИСТОЧНИК" / "КАМЕРА" / "ЗВУК" / "ЗАПИСЬ"), and a footer with "Мои записи"/"Выход".
/// Visuals follow `Theme.Launcher` — the flat/light design system mirrored from
/// `apps/web/app/globals.css` (cream background, solid white cards, flat accent fills, no
/// gradients). Every row's height is driven purely by its content — no fixed window size
/// clips it (see `LauncherWindowController`, which measures and resizes the panel to fit
/// this view).
struct LauncherIdleView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var selfPreview: SelfPreviewController

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var displays: [DisplayInfo] = []

    private static let previewWidth: CGFloat = 328
    private static let previewHeight: CGFloat = previewWidth * 9 / 16
    private static let cameraOffRowHeight: CGFloat = 44
    private static let outerPadding: CGFloat = 18

    var body: some View {
        VStack(spacing: Theme.Launcher.Spacing.sectionGap) {
            selfPreviewArea

            recordButton

            VStack(spacing: Theme.Launcher.Spacing.sectionGap) {
                sourceSection
                cameraSection
                soundSection
                recordingSection
            }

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
                    .frame(width: 12, height: 12)
                Text("Записать")
                if isPreparing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
            }
        }
        .buttonStyle(.launcherPrimary)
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
            RoundedRectangle(cornerRadius: Theme.Launcher.Radius.card, style: .continuous)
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
                .clipShape(RoundedRectangle(cornerRadius: Theme.Launcher.Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Launcher.Radius.card, style: .continuous)
                        .strokeBorder(Theme.Launcher.line, lineWidth: 1)
                )
        }
    }

    /// Compact placeholder shown instead of the full 16:9 preview box when the camera is
    /// off — a huge empty rectangle with nothing in it read as broken/amateur.
    private var cameraOffRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "video.slash")
                .font(.system(size: 14))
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
        .background(Theme.Launcher.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous)
                .strokeBorder(Theme.Launcher.line, lineWidth: 1)
        )
    }

    private var cameraNoAccessPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "video.slash")
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.5))
            Text("Нет доступа к камере")
                .font(.system(size: 12))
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

    // MARK: - Section groups

    private var sourceSection: some View {
        LauncherSectionCard(title: "ИСТОЧНИК") {
            LauncherSettingsRow(label: "Экран") {
                LauncherMenuField(
                    items: displays.map { .init(Optional($0.displayID), $0.name) },
                    selection: $viewModel.selectedDisplayID,
                    placeholder: "Нет дисплеев"
                )
            }
        }
    }

    private var cameraSection: some View {
        LauncherSectionCard(title: "КАМЕРА") {
            LauncherSettingsRow(label: "Камера") {
                Toggle("", isOn: $viewModel.cameraEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.Launcher.accent)
            }
            if viewModel.cameraEnabled {
                Theme.Launcher.separator
                devicePicker(devices: cameras, selection: $viewModel.selectedCameraID)
                cameraBackgroundRow
            }
        }
    }

    private var soundSection: some View {
        LauncherSectionCard(title: "ЗВУК") {
            LauncherSettingsRow(label: "Микрофон") {
                Toggle("", isOn: $viewModel.micEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.Launcher.accent)
            }
            if viewModel.micEnabled {
                Theme.Launcher.separator
                devicePicker(devices: microphones, selection: $viewModel.selectedMicID)
            }
        }
    }

    private var recordingSection: some View {
        LauncherSectionCard(title: "ЗАПИСЬ") {
            LauncherSettingsRow(label: "Качество") {
                LauncherMenuField(
                    items: QualityPreset.allCases.map { .init($0, presetLabel($0)) },
                    selection: $viewModel.preset
                )
            }
            Theme.Launcher.separator
            LauncherSettingsRow(label: "Курсор") {
                Toggle("", isOn: $viewModel.cursorEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.Launcher.accent)
            }
        }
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
        .frame(height: 34)
    }

    // MARK: - Camera background (compact)

    private enum CameraBackgroundKind: Hashable { case none, blur, color }

    private static let cameraBackgroundColorPresets = ["#191919", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"]

    private var cameraBackgroundRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            LauncherSettingsRow(label: "Фон камеры", indented: true) {
                cameraBackgroundSegmentedControl
            }

            switch cameraBackgroundKindBinding.wrappedValue {
            case .none: EmptyView()
            case .blur:
                HStack {
                    Text("Интенсивность")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.Launcher.textMuted)
                    Slider(value: cameraBlurIntensityBinding, in: 0.3...1.0, step: 0.05)
                        .tint(Theme.Launcher.accent)
                }
                .padding(.leading, 16)
            case .color:
                HStack(spacing: 10) {
                    ForEach(Self.cameraBackgroundColorPresets, id: \.self) { hex in
                        cameraBackgroundColorSwatch(hex)
                    }
                }
                .padding(.leading, 16)
            }
        }
    }

    /// Custom capsule segmented control — the system `.pickerStyle(.segmented)` renders in
    /// system blue, which clashes with the brand rose everywhere else in this panel; this
    /// matches the accent instead (selected segment filled `Theme.Launcher.accent`,
    /// unselected transparent with a muted label).
    private var cameraBackgroundSegmentedControl: some View {
        HStack(spacing: 2) {
            cameraBackgroundSegment(title: "Нет", kind: .none)
            cameraBackgroundSegment(title: "Размытие", kind: .blur)
            cameraBackgroundSegment(title: "Цвет", kind: .color)
        }
        .padding(3)
        .background(Theme.Launcher.background)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Theme.Launcher.line, lineWidth: 1))
    }

    private func cameraBackgroundSegment(title: String, kind: CameraBackgroundKind) -> some View {
        let selected = cameraBackgroundKindBinding.wrappedValue == kind
        return Button {
            cameraBackgroundKindBinding.wrappedValue = kind
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(selected ? .white : Theme.Launcher.textMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(selected ? Theme.Launcher.accent : Color.clear)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func cameraBackgroundColorSwatch(_ hex: String) -> some View {
        let selected = cameraBackgroundColorHex.caseInsensitiveCompare(hex) == .orderedSame
        return Button {
            viewModel.cameraBackground = .color(hex: hex)
        } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 26, height: 26)
                .overlay(
                    Circle()
                        .stroke(selected ? Theme.Launcher.textPrimary : Theme.Launcher.line,
                                lineWidth: selected ? 2 : 1)
                )
        }
        .buttonStyle(.plain)
    }

    private var cameraBackgroundColorHex: String {
        if case .color(let hex) = viewModel.cameraBackground { return hex }
        return Self.cameraBackgroundColorPresets[0]
    }

    private var cameraBackgroundKindBinding: Binding<CameraBackgroundKind> {
        Binding(
            get: {
                switch viewModel.cameraBackground {
                case .none: return .none
                case .blur: return .blur
                case .color: return .color
                }
            },
            set: { kind in
                switch kind {
                case .none: viewModel.cameraBackground = nil
                case .blur: viewModel.cameraBackground = .blur(intensity: 0.7)
                case .color: viewModel.cameraBackground = .color(hex: cameraBackgroundColorHex)
                }
            }
        )
    }

    private var cameraBlurIntensityBinding: Binding<Double> {
        Binding(
            get: {
                if case .blur(let intensity) = viewModel.cameraBackground { return intensity }
                return 0.7
            },
            set: { intensity in viewModel.cameraBackground = .blur(intensity: intensity) }
        )
    }

    // MARK: - Helpers

    private func loadDisplays() async {
        guard let resolved = try? await DisplayInfo.allDisplays() else { return }
        displays = resolved
        if viewModel.selectedDisplayID == nil {
            viewModel.selectedDisplayID = resolved.first?.displayID
        }
    }

    private func devicePicker(devices: [CaptureDevice], selection: Binding<String?>) -> some View {
        LauncherSettingsRow(label: "Устройство", indented: true) {
            LauncherMenuField(
                items: [LauncherMenuField<String?>.Item(nil, "По умолчанию")]
                    + devices.map { .init($0.id, $0.name) },
                selection: selection
            )
        }
    }

    private func presetLabel(_ preset: QualityPreset) -> String {
        switch preset {
        case .p720: "720p"
        case .p1080: "1080p"
        case .p4k: "4K"
        case .native: "Исходное разрешение"
        }
    }
}

/// One label+control row inside a `LauncherSectionCard` — the single reusable building
/// block every settings row goes through, so spacing and alignment can't drift row to row.
/// `indented` pushes "Устройство"/"Фон камеры" sub-rows in under their parent toggle.
struct LauncherSettingsRow<Content: View>: View {
    let label: String
    var indented: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            Text(label)
                .font(.system(size: indented ? 12 : 13))
                .foregroundStyle(indented ? Theme.Launcher.textMuted : Theme.Launcher.textPrimary)
            Spacer(minLength: 12)
            content()
                .frame(maxWidth: 200, alignment: .trailing)
        }
        .frame(minHeight: 34)
        .padding(.leading, indented ? 16 : 0)
    }
}

/// One labelled settings group ("ИСТОЧНИК" / "КАМЕРА" / "ЗВУК" / "ЗАПИСЬ") — an uppercase,
/// tracked, muted section label above its own solid-white card, replacing the single flat
/// dark settings card every row used to be crammed into.
private struct LauncherSectionCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Theme.Launcher.sectionLabel(title)
                .padding(.leading, 2)

            VStack(alignment: .leading, spacing: 6) {
                content()
            }
            .padding(14)
            .background(Theme.Launcher.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Launcher.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Launcher.Radius.card, style: .continuous)
                    .strokeBorder(Theme.Launcher.line, lineWidth: 1)
            )
        }
    }
}

/// Footer link ("Мои записи" / "Выход") — a real, readable button (13pt, muted text) with a
/// hover underline, replacing the earlier near-invisible tertiary-opacity text.
private struct FooterLinkButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Theme.Launcher.textMuted)
                .underline(isHovering)
                .padding(.horizontal, 8)
                .frame(height: 34)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
