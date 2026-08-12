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
            .frame(height: 44)
            .background(Theme.accent)
            .clipShape(Capsule())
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
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Theme.canvasBackground)
            .frame(width: Self.previewWidth, height: Self.previewHeight)
            .overlay {
                if !viewModel.cameraEnabled {
                    cameraOffPlaceholder
                } else if selfPreview.authorization == .denied {
                    cameraNoAccessPlaceholder
                } else if let session = selfPreview.captureSession {
                    SelfPreviewLayerView(session: session)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            }

            Theme.separator

            LauncherSettingsRow(label: "Камера") {
                Toggle("", isOn: $viewModel.cameraEnabled).labelsHidden()
            }
            if viewModel.cameraEnabled {
                devicePicker(devices: cameras, selection: $viewModel.selectedCameraID)
                cameraBackgroundRow
            }

            Theme.separator

            LauncherSettingsRow(label: "Микрофон") {
                Toggle("", isOn: $viewModel.micEnabled).labelsHidden()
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
            }

            LauncherSettingsRow(label: "Курсор") {
                Toggle("", isOn: $viewModel.cursorEnabled).labelsHidden()
            }
        }
        .padding(12)
        .background(Theme.sidebarBackground)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sectionCard, style: .continuous))
    }

    // MARK: - Footer

    private var footerRow: some View {
        HStack {
            Button("Открыть проект…", action: onOpenExistingProject)
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            Spacer()

            Button("Выход") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(.tertiary)
        }
        .frame(height: 32)
    }

    // MARK: - Camera background (compact)

    private enum CameraBackgroundKind: Hashable { case none, blur, color }

    private static let cameraBackgroundColorPresets = ["#141418", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"]

    private var cameraBackgroundRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            LauncherSettingsRow(label: "Фон камеры", indented: true) {
                Picker("", selection: cameraBackgroundKindBinding) {
                    Text("Нет").tag(CameraBackgroundKind.none)
                    Text("Размытие").tag(CameraBackgroundKind.blur)
                    Text("Цвет").tag(CameraBackgroundKind.color)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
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
                .font(.system(size: 13))
                .foregroundStyle(indented ? .secondary : .primary)
            Spacer(minLength: 12)
            content()
                .frame(maxWidth: 190, alignment: .trailing)
        }
        .padding(.leading, indented ? Theme.Spacing.md : 0)
    }
}
