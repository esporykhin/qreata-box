import AppKit
import EditModel
import Recorder
import SwiftUI

/// The idle-state content of the Loom-style launcher panel (`LauncherView`): a live
/// self-preview filling most of the top of the panel, compact labeled setting rows below
/// it, and the "Записать" call to action at the bottom. Replaces the old two-step
/// "idle popover → separate `RecordSetupView` screen" flow — every setting lives on this
/// one screen now, Loom-style.
struct LauncherIdleView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var selfPreview: SelfPreviewController
    let onOpenExistingProject: () -> Void

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var displays: [DisplayInfo] = []

    private static let previewHeight: CGFloat = 190

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            selfPreviewArea

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    row("Экран") {
                        Picker("", selection: $viewModel.selectedDisplayID) {
                            ForEach(displays, id: \.displayID) { display in
                                Text(display.name).tag(Optional(display.displayID))
                            }
                        }
                        .labelsHidden()
                    }

                    row("Камера") {
                        Toggle("", isOn: $viewModel.cameraEnabled).labelsHidden()
                    }
                    if viewModel.cameraEnabled {
                        devicePicker(title: "Устройство камеры", devices: cameras,
                                    selection: $viewModel.selectedCameraID)
                        cameraBackgroundRow
                    }

                    row("Микрофон") {
                        Toggle("", isOn: $viewModel.micEnabled).labelsHidden()
                    }
                    if viewModel.micEnabled {
                        devicePicker(title: "Устройство микрофона", devices: microphones,
                                    selection: $viewModel.selectedMicID)
                    }

                    row("Курсор") {
                        Toggle("", isOn: $viewModel.cursorEnabled).labelsHidden()
                    }

                    row("Качество") {
                        Picker("", selection: $viewModel.preset) {
                            ForEach(QualityPreset.allCases, id: \.self) { preset in
                                Text(presetLabel(preset)).tag(preset)
                            }
                        }
                        .labelsHidden()
                    }
                }
                .padding(.vertical, 2)
            }

            VStack(spacing: 6) {
                Button("Записать") {
                    Task { await viewModel.startRecording() }
                }
                .buttonStyle(.qreataPrimary)
                .keyboardShortcut(.defaultAction)

                Button("Открыть проект…", action: onOpenExistingProject)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Button("Выход") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(Theme.Spacing.md)
        .onAppear {
            cameras = DeviceCatalog.cameras()
            microphones = DeviceCatalog.microphones()
            Task { await loadDisplays() }
        }
    }

    // MARK: - Self preview

    @ViewBuilder
    private var selfPreviewArea: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .fill(Theme.canvasBackground)
            .frame(height: Self.previewHeight)
            .overlay {
                if viewModel.cameraEnabled, let session = selfPreview.captureSession {
                    SelfPreviewLayerView(session: session)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                } else {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                }
            }
    }

    // MARK: - Camera background (compact)

    private enum CameraBackgroundKind: Hashable { case none, blur, color }

    private static let cameraBackgroundColorPresets = ["#141418", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"]

    private var cameraBackgroundRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Фон камеры") {
                Picker("", selection: cameraBackgroundKindBinding) {
                    Text("Нет").tag(CameraBackgroundKind.none)
                    Text("Размытие").tag(CameraBackgroundKind.blur)
                    Text("Цвет").tag(CameraBackgroundKind.color)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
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
                HStack(spacing: 6) {
                    ForEach(Self.cameraBackgroundColorPresets, id: \.self) { hex in
                        cameraBackgroundColorSwatch(hex)
                    }
                }
                .padding(.leading, Theme.Spacing.md)
            }
        }
        .padding(.leading, Theme.Spacing.md)
    }

    private func cameraBackgroundColorSwatch(_ hex: String) -> some View {
        let selected = cameraBackgroundColorHex.caseInsensitiveCompare(hex) == .orderedSame
        return Button {
            viewModel.cameraBackground = .color(hex: hex)
        } label: {
            RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                .fill(Color(hex: hex))
                .frame(width: 16, height: 16)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                        .stroke(selected ? Theme.accent : .clear, lineWidth: 2)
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

    private func row(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
            Spacer()
            control()
        }
    }

    private func devicePicker(title: String, devices: [CaptureDevice],
                              selection: Binding<String?>) -> some View {
        row(title) {
            Picker("", selection: selection) {
                Text("По умолчанию").tag(String?.none)
                ForEach(devices) { device in
                    Text(device.name).tag(String?.some(device.id))
                }
            }
            .labelsHidden()
        }
        .padding(.leading, Theme.Spacing.md)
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
