import EditModel
import SwiftUI

/// "Камера" effects-panel card: enable toggle, shape/size, hide-on-segment controls, and
/// virtual-background picker for the camera bubble layer. Split out of `EffectsPanelView`
/// — bindings/actions moved verbatim, only wrapped in the new card styling. Only shown
/// when the project has a camera recording (see `EffectsPanelView`).
struct CameraSection: View {
    @ObservedObject var viewModel: EditorViewModel
    @State private var cameraHexInput = ""

    /// Which of the "Фон" picker's three options is selected — derived from
    /// `CameraLayer.background`, not stored itself.
    private enum BackgroundKind: Hashable {
        case none, blur, color
    }

    /// Color swatch presets for the camera background, a subset of `Theme`'s palette.
    private static let backgroundColorPresets = [
        "#141418", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.camera"), icon: "person.crop.circle")

            Toggle(QreataL10n.tr("effects.enable"), isOn: cameraEnabledBinding)

            if let camera = viewModel.state.cameraLayer, camera.enabled {
                // Root cause of Defect 2's clipping: this picker used to render its
                // "Форма" label inline (the default for a non-`.labelsHidden()` macOS
                // picker AND spell out "Прямоугольник" in full — together the widest
                // row in the whole panel, wide enough to overflow past the panel's right
                // edge at both 320pt and 340pt. `.labelsHidden()` (already used by every
                // other segmented picker in this panel — see `BackgroundSection`) plus a
                // same-length abbreviation as "Скругл." fixes it without losing meaning
                // (a shape picker's own segment icons/labels are self-explanatory next
                // to the "Форма" section header two lines up).
                QreataSegmentedPicker(selection: cameraShapeBinding, options: [
                    (.circle, QreataL10n.tr("effects.circle")), (.rounded, QreataL10n.tr("effects.rounded")), (.square, QreataL10n.tr("effects.rectangle"))
                ])

                QreataLabeledSlider(QreataL10n.tr("effects.size"), valueText: "\(Int(camera.size)) %",
                                     value: cameraSizeBinding, in: 5...50, step: 1)

                Text(QreataL10n.tr("effects.dragCameraHint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button(QreataL10n.tr("effects.hideCameraOnSegment"), action: hideCameraOnCurrentSegment)
                    .buttonStyle(.qreataSecondary)
                    .disabled(currentSegmentRange == nil)

                Theme.Light.separator

                Text(QreataL10n.tr("effects.background")).font(.caption).foregroundStyle(.secondary)

                QreataSegmentedPicker(selection: backgroundKindBinding, options: [
                    (.none, QreataL10n.tr("effects.none")), (.blur, QreataL10n.tr("effects.blur")), (.color, QreataL10n.tr("effects.color"))
                ])

                switch backgroundKindBinding.wrappedValue {
                case .none: EmptyView()
                case .blur: blurBackgroundControls
                case .color: colorBackgroundControls
                }
            }
        }
        .qreataSectionCard()
    }

    private var blurBackgroundControls: some View {
        QreataLabeledSlider(QreataL10n.tr("effects.intensity"),
                             valueText: String(format: "%.2f", blurIntensityBinding.wrappedValue),
                             value: blurIntensityBinding, in: 0.3...1.0, step: 0.05)
    }

    private var colorBackgroundControls: some View {
        HStack(spacing: 6) {
            ForEach(Self.backgroundColorPresets, id: \.self) { hex in
                backgroundColorSwatch(hex)
            }
            TextField("#1A1A2E", text: $cameraHexInput)
                .qreataField()
                .frame(width: 104)
                .monospacedDigit()
                .onSubmit { commitCameraHex() }
        }
        .onAppear { cameraHexInput = backgroundColorHex.uppercased() }
    }

    private func backgroundColorSwatch(_ hex: String) -> some View {
        let selected = backgroundColorHex.caseInsensitiveCompare(hex) == .orderedSame
        return Button {
            updateCameraLayer { $0.background = .color(hex: hex) }
        } label: {
            RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                .fill(Color(hex: hex))
                .frame(width: 20, height: 20)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                        .stroke(selected ? Theme.accent : .clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .pointingCursor()
    }

    /// The custom color field currently shown for `.color` — the layer's stored
    /// hex when the effect is already `.color`, otherwise the first preset (used as the
    /// picker's starting point right after switching from "Нет"/"Размытие").
    private var backgroundColorHex: String {
        if case .color(let hex) = viewModel.state.cameraLayer?.background { return hex }
        return Self.backgroundColorPresets[0]
    }

    private func commitCameraHex() {
        let normalized = cameraHexInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalized.range(of: "^#[0-9A-F]{6}$", options: .regularExpression) != nil else {
            cameraHexInput = backgroundColorHex.uppercased()
            return
        }
        cameraHexInput = normalized
        updateCameraLayer { $0.background = .color(hex: normalized) }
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

    private var backgroundKindBinding: Binding<BackgroundKind> {
        Binding(
            get: {
                switch viewModel.state.cameraLayer?.background {
                case .none: return .none
                case .blur: return .blur
                case .color: return .color
                }
            },
            set: { kind in
                switch kind {
                case .none:
                    viewModel.setCameraBackground(nil)
                case .blur:
                    viewModel.setCameraBackground(.blur(intensity: 0.7))
                case .color:
                    viewModel.setCameraBackground(.color(hex: backgroundColorHex))
                }
            }
        )
    }

    private var blurIntensityBinding: Binding<Double> {
        Binding(
            get: {
                if case .blur(let intensity) = viewModel.state.cameraLayer?.background { return intensity }
                return 0.7
            },
            set: { intensity in updateCameraLayer { $0.background = .blur(intensity: intensity) } }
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
