import EditModel
import Recorder
import SwiftUI

/// Record-setup screen shown inline in the menu-bar popover before recording starts:
/// display picker, camera/mic toggles + device pickers, quality preset, a "Назад" button
/// that returns to the idle popover content, and "Записать" which kicks off
/// `RecorderViewModel.startRecording()`.
public struct RecordSetupView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @Binding var isPresented: Bool

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var displays: [DisplayInfo] = []

    public init(viewModel: RecorderViewModel, isPresented: Binding<Bool>) {
        self.viewModel = viewModel
        self._isPresented = isPresented
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("Настройка записи")
                .font(.system(size: 12, weight: .bold))
                .tracking(1.2)

            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                row("Дисплей") {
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
                    cameraBackgroundControls
                }

                row("Микрофон") {
                    Toggle("", isOn: $viewModel.micEnabled).labelsHidden()
                }
                if viewModel.micEnabled {
                    devicePicker(title: "Устройство микрофона", devices: microphones,
                                selection: $viewModel.selectedMicID)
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

            HStack(spacing: Theme.Spacing.sm) {
                Button("Назад") { isPresented = false }
                    .buttonStyle(.qreataSecondary)

                Button("Записать") {
                    isPresented = false
                    Task { await viewModel.startRecording() }
                }
                .buttonStyle(.qreataPrimary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.md)
        .frame(width: 320)
        .onAppear {
            cameras = DeviceCatalog.cameras()
            microphones = DeviceCatalog.microphones()
            Task { await loadDisplays() }
        }
    }

    /// Loads the shareable displays for the picker. `SCShareableContent` is async, so this
    /// runs after the first render; the picker just shows nothing until it resolves. If the
    /// view model has no selection yet, defaults it to the first (main) display so the
    /// picker always shows a concrete choice while `nil` still means "main" to the VM.
    private func loadDisplays() async {
        guard let resolved = try? await DisplayInfo.allDisplays() else { return }
        displays = resolved
        if viewModel.selectedDisplayID == nil {
            viewModel.selectedDisplayID = resolved.first?.displayID
        }
    }

    /// Labeled row: label left, control right — used for every picker/toggle in this
    /// screen so they read as one consistent settings list.
    private func row(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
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

    // MARK: - Camera background (Task 8)

    /// Which of the "Фон камеры" picker's three options is selected — derived from
    /// `RecorderViewModel.cameraBackground`, not stored itself. Mirrors `CameraSection`'s
    /// own `BackgroundKind` (the post-recording editor picker) so the choice reads the
    /// same way in both places.
    private enum CameraBackgroundKind: Hashable {
        case none, blur, color
    }

    /// Color swatch presets, a subset of `Theme`'s palette — same set `CameraSection` uses.
    private static let cameraBackgroundColorPresets = [
        "#141418", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"
    ]

    private var cameraBackgroundControls: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            row("Фон камеры") {
                Picker("", selection: cameraBackgroundKindBinding) {
                    Text("Нет").tag(CameraBackgroundKind.none)
                    Text("Размытие").tag(CameraBackgroundKind.blur)
                    Text("Цвет").tag(CameraBackgroundKind.color)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
            }

            switch cameraBackgroundKindBinding.wrappedValue {
            case .none: EmptyView()
            case .blur: cameraBlurControls
            case .color: cameraColorControls
            }
        }
        .padding(.leading, Theme.Spacing.md)
    }

    private var cameraBlurControls: some View {
        HStack {
            Text("Интенсивность")
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(value: cameraBlurIntensityBinding, in: 0.3...1.0, step: 0.05)
            Text(String(format: "%.2f", cameraBlurIntensityBinding.wrappedValue))
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var cameraColorControls: some View {
        HStack(spacing: 6) {
            ForEach(Self.cameraBackgroundColorPresets, id: \.self) { hex in
                cameraBackgroundColorSwatch(hex)
            }
        }
    }

    private func cameraBackgroundColorSwatch(_ hex: String) -> some View {
        let selected = cameraBackgroundColorHex.caseInsensitiveCompare(hex) == .orderedSame
        return Button {
            viewModel.cameraBackground = .color(hex: hex)
        } label: {
            RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                .fill(Color(hex: hex))
                .frame(width: 18, height: 18)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                        .stroke(selected ? Theme.accent : .clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
    }

    /// The color swatch currently highlighted for `.color` — the layer's stored hex when
    /// the effect is already `.color`, otherwise the first preset (used as the picker's
    /// starting point right after switching from "Нет"/"Размытие").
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
                case .none:
                    viewModel.cameraBackground = nil
                case .blur:
                    viewModel.cameraBackground = .blur(intensity: 0.7)
                case .color:
                    viewModel.cameraBackground = .color(hex: cameraBackgroundColorHex)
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

    private func presetLabel(_ preset: QualityPreset) -> String {
        switch preset {
        case .p720: "720p"
        case .p1080: "1080p"
        case .p4k: "4K"
        case .native: "Исходное разрешение"
        }
    }
}
