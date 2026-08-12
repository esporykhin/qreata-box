import AppKit
import EditModel
import Recorder
import SwiftUI

/// The idle-state content of the Loom-style launcher panel (`LauncherView`): a live
/// self-preview, a full-width "Записать" capsule button, a settings card grouping every
/// recording option, and a footer with "Открыть проект…"/"Выход". Every row's height is
/// driven purely by its content — no fixed window size clips it (see
/// `LauncherWindowController`, which measures and resizes the panel to fit this view).
struct LauncherIdleView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var selfPreview: SelfPreviewController
    let onOpenExistingProject: () -> Void

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var displays: [DisplayInfo] = []

    private static let previewWidth: CGFloat = 328
    private static let previewHeight: CGFloat = 184

    var body: some View {
        VStack(spacing: 14) {
            selfPreviewArea

            recordButton

            settingsCard

            footerRow
        }
        .padding(16)
        .onAppear {
            cameras = DeviceCatalog.cameras()
            microphones = DeviceCatalog.microphones()
            Task { await loadDisplays() }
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
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                if isPreparing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(Theme.accent)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isPreparing)
        .opacity(isPreparing ? 0.7 : 1)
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
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Theme.canvasBackground)
            .frame(width: Self.previewWidth, height: Self.previewHeight)
            .overlay {
                if !viewModel.cameraEnabled {
                    cameraOffPlaceholder
                } else if selfPreview.authorization == .denied {
                    cameraNoAccessPlaceholder
                } else if let session = selfPreview.captureSession {
                    SelfPreviewLayerView(session: session)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    ProgressView()
                }
            }
    }

    private var cameraOffPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "video.slash")
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text("Камера выключена")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Включить") {
                viewModel.cameraEnabled = true
            }
            .buttonStyle(.qreataSecondary)
            .controlSize(.small)
            .fixedSize()
        }
    }

    private var cameraNoAccessPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "video.slash")
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text("Нет доступа к камере")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Открыть настройки") {
                PermissionsServiceLive().openSettings(for: .camera)
            }
            .buttonStyle(.qreataSecondary)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, Theme.Spacing.md)
    }

    // MARK: - Settings card

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            LauncherSettingsRow(label: "Экран") {
                Picker("", selection: $viewModel.selectedDisplayID) {
                    ForEach(displays, id: \.displayID) { display in
                        Text(display.name).tag(Optional(display.displayID))
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .qreataPickerChrome()
            }

            Theme.separator

            LauncherSettingsRow(label: "Камера") {
                Toggle("", isOn: $viewModel.cameraEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
            }
            if viewModel.cameraEnabled {
                devicePicker(devices: cameras, selection: $viewModel.selectedCameraID)
                cameraBackgroundRow
            }

            Theme.separator

            LauncherSettingsRow(label: "Микрофон") {
                Toggle("", isOn: $viewModel.micEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
            }
            if viewModel.micEnabled {
                devicePicker(devices: microphones, selection: $viewModel.selectedMicID)
            }

            Theme.separator

            LauncherSettingsRow(label: "Качество") {
                Picker("", selection: $viewModel.preset) {
                    ForEach(QualityPreset.allCases, id: \.self) { preset in
                        Text(presetLabel(preset)).tag(preset)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .qreataPickerChrome()
            }

            LauncherSettingsRow(label: "Курсор") {
                Toggle("", isOn: $viewModel.cursorEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
            }
        }
        .padding(12)
        .background(Theme.sidebarBackground)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sectionCard, style: .continuous))
    }

    // MARK: - Footer

    private var footerRow: some View {
        HStack {
            FooterLinkButton(title: "Открыть проект…", action: onOpenExistingProject)
            Spacer()
            FooterLinkButton(title: "Выход") {
                NSApplication.shared.terminate(nil)
            }
        }
        .frame(height: 34)
    }

    // MARK: - Camera background (compact)

    private enum CameraBackgroundKind: Hashable { case none, blur, color }

    private static let cameraBackgroundColorPresets = ["#141418", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"]

    private var cameraBackgroundRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            LauncherSettingsRow(label: "Фон камеры", indented: true) {
                cameraBackgroundSegmentedControl
            }

            switch cameraBackgroundKindBinding.wrappedValue {
            case .none: EmptyView()
            case .blur:
                HStack {
                    Text("Интенсивность").font(.caption2).foregroundStyle(.secondary)
                    Slider(value: cameraBlurIntensityBinding, in: 0.3...1.0, step: 0.05)
                }
                .padding(.leading, Theme.Spacing.md)
            case .color:
                HStack(spacing: 8) {
                    ForEach(Self.cameraBackgroundColorPresets, id: \.self) { hex in
                        cameraBackgroundColorSwatch(hex)
                    }
                }
                .padding(.leading, Theme.Spacing.md)
            }
        }
    }

    /// Custom capsule segmented control — the system `.pickerStyle(.segmented)` renders in
    /// system blue, which clashes with the brand rose everywhere else in this panel; this
    /// matches the accent instead (selected segment filled `Theme.accent`, unselected
    /// transparent with a dim label).
    private var cameraBackgroundSegmentedControl: some View {
        HStack(spacing: 2) {
            cameraBackgroundSegment(title: "Нет", kind: .none)
            cameraBackgroundSegment(title: "Размытие", kind: .blur)
            cameraBackgroundSegment(title: "Цвет", kind: .color)
        }
        .padding(3)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule())
    }

    private func cameraBackgroundSegment(title: String, kind: CameraBackgroundKind) -> some View {
        let selected = cameraBackgroundKindBinding.wrappedValue == kind
        return Button {
            cameraBackgroundKindBinding.wrappedValue = kind
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(selected ? .white : .white.opacity(0.65))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(selected ? Theme.accent : Color.clear)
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
                .frame(width: 24, height: 24)
                .overlay(
                    Circle()
                        .stroke(selected ? Theme.accent : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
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
            Picker("", selection: selection) {
                Text("По умолчанию").tag(String?.none)
                ForEach(devices) { device in
                    Text(device.name).tag(String?.some(device.id))
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .qreataPickerChrome()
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

/// One label+control row in the launcher's settings card — the single reusable building
/// block every settings row goes through (`LauncherIdleView.settingsCard`), so spacing and
/// alignment can't drift row to row. `indented` pushes "Устройство"/"Фон камеры" sub-rows
/// in under their parent toggle by `Theme.Spacing.md`.
struct LauncherSettingsRow<Content: View>: View {
    let label: String
    var indented: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            Text(label)
                .font(.system(size: indented ? 12 : 13))
                .foregroundStyle(indented ? .white.opacity(0.62) : .white.opacity(0.92))
            Spacer(minLength: 12)
            content()
                .frame(maxWidth: 190, alignment: .trailing)
        }
        .padding(.leading, indented ? Theme.Spacing.md : 0)
    }
}

/// Wraps a `Picker` with brand chrome — `.menu` style (never the default `.automatic`,
/// which can render as a bare-text control with no visible affordance), a white tint so
/// the disclosure/value reads clearly against the dark panel, and a subtle rounded
/// background so it reads as a control rather than plain text sitting in the row.
private extension View {
    func qreataPickerChrome() -> some View {
        self
            .pickerStyle(.menu)
            .tint(.white)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Footer link ("Открыть проект…" / "Выход") — a real, readable button (13pt, 70% white)
/// with a hover highlight, replacing the earlier near-invisible tertiary-opacity text.
private struct FooterLinkButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 8)
                .frame(height: 34)
                .background(isHovering ? Color.white.opacity(0.08) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
