import AppKit
import Recorder
import SwiftUI

/// Record-setup screen shown inline in the menu-bar popover before recording starts: main
/// display (fixed, disabled for now — multi-display selection is a future task),
/// camera/mic toggles + device pickers, quality preset, a "Назад" button that returns to
/// the idle popover content, and "Записать" which kicks off `RecorderViewModel.startRecording()`.
public struct RecordSetupView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @Binding var isPresented: Bool

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []

    public init(viewModel: RecorderViewModel, isPresented: Binding<Bool>) {
        self.viewModel = viewModel
        self._isPresented = isPresented
    }

    public var body: some View {
        Form {
            Picker("Дисплей", selection: .constant(0)) {
                Text(mainDisplayName).tag(0)
            }
            .disabled(true)

            Toggle("Камера", isOn: $viewModel.cameraEnabled)
            if viewModel.cameraEnabled {
                devicePicker(title: "Устройство камеры", devices: cameras,
                            selection: $viewModel.selectedCameraID)
            }

            Toggle("Микрофон", isOn: $viewModel.micEnabled)
            if viewModel.micEnabled {
                devicePicker(title: "Устройство микрофона", devices: microphones,
                            selection: $viewModel.selectedMicID)
            }

            Picker("Качество", selection: $viewModel.preset) {
                ForEach(QualityPreset.allCases, id: \.self) { preset in
                    Text(presetLabel(preset)).tag(preset)
                }
            }

            HStack {
                Spacer()
                Button("Назад") { isPresented = false }
                Button("Записать") {
                    isPresented = false
                    Task { await viewModel.startRecording() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 320)
        .onAppear {
            cameras = DeviceCatalog.cameras()
            microphones = DeviceCatalog.microphones()
        }
    }

    private func devicePicker(title: String, devices: [CaptureDevice],
                              selection: Binding<String?>) -> some View {
        Picker(title, selection: selection) {
            Text("По умолчанию").tag(String?.none)
            ForEach(devices) { device in
                Text(device.name).tag(String?.some(device.id))
            }
        }
    }

    private var mainDisplayName: String {
        NSScreen.main?.localizedName ?? "Основной дисплей"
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
