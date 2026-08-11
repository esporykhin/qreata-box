import EditModel
import SwiftUI

/// "Камера" effects-panel card: enable toggle, shape/size, and hide-on-segment controls
/// for the camera bubble layer. Split out of `EffectsPanelView` — bindings/actions moved
/// verbatim, only wrapped in the new card styling. Only shown when the project has a
/// camera recording (see `EffectsPanelView`).
struct CameraSection: View {
    @ObservedObject var viewModel: EditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader("Камера", icon: "person.crop.circle")

            Toggle("Включить", isOn: cameraEnabledBinding)

            if let camera = viewModel.state.cameraLayer, camera.enabled {
                Picker("Форма", selection: cameraShapeBinding) {
                    Text("Кружок").tag(CameraShape.circle)
                    Text("Скругл.").tag(CameraShape.rounded)
                    Text("Прямоугольник").tag(CameraShape.square)
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("Размер")
                    Slider(value: cameraSizeBinding, in: 5...50, step: 1)
                    Text("\(Int(camera.size))")
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }

                Text("Перетащите кружочек на превью")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Скрыть на этом участке", action: hideCameraOnCurrentSegment)
                    .buttonStyle(.qreataSecondary)
                    .disabled(currentSegmentRange == nil)
            }
        }
        .qreataSectionCard()
    }

    private var cameraEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.state.cameraLayer?.enabled ?? false },
            set: { enabled in updateCameraLayer { $0.enabled = enabled } }
        )
    }

    private var cameraShapeBinding: Binding<CameraShape> {
        Binding(
            get: { viewModel.state.cameraLayer?.shape ?? .circle },
            set: { shape in updateCameraLayer { $0.shape = shape } }
        )
    }

    private var cameraSizeBinding: Binding<Double> {
        Binding(
            get: { viewModel.state.cameraLayer?.size ?? 20 },
            set: { size in updateCameraLayer { $0.size = size } }
        )
    }

    /// Applies `mutate` to the current camera layer, creating a default one first if
    /// none exists yet (e.g. the very first time the toggle is switched on), then
    /// clamps and commits.
    private func updateCameraLayer(_ mutate: (inout CameraLayer) -> Void) {
        var layer = viewModel.state.cameraLayer ?? CameraLayer(
            enabled: false, shape: .circle, x: 50, y: 50, size: 20, hiddenRanges: [])
        mutate(&layer)
        viewModel.setCameraLayer(CameraLayerLogic.clamp(layer))
    }

    private var currentSegmentRange: TimeRange? {
        let t = viewModel.playheadSource
        guard let segment = viewModel.state.segments.first(where: { t >= $0.start && t <= $0.end }) else {
            return nil
        }
        return TimeRange(start: segment.start, end: segment.end)
    }

    private func hideCameraOnCurrentSegment() {
        guard let camera = viewModel.state.cameraLayer, let range = currentSegmentRange else { return }
        viewModel.setCameraLayer(CameraLayerLogic.toggleHidden(camera, range: range))
    }
}
