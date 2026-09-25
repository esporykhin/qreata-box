import EditModel
import SwiftUI

struct CameraLayoutSection: View {
    @ObservedObject var viewModel: EditorViewModel
    @State private var appliesToCurrentSegment = false

    var body: some View {
        if let baseCamera = viewModel.state.cameraLayer, baseCamera.enabled {
            let camera = effectiveCamera(baseCamera)
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Theme.sectionHeader(QreataL10n.tr("effects.cameraLayout"), icon: "rectangle.split.2x1")
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(QreataL10n.tr("effects.cameraLayoutThisSegment"), isOn: $appliesToCurrentSegment)
                        .toggleStyle(.switch)
                        .disabled(currentSegmentRange == nil)
                    if appliesToCurrentSegment {
                        Text(segmentBindingDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                QreataSegmentedPicker(selection: Binding(
                    get: { camera.layout },
                    set: { value in update(animated: true) { $0.layout = value } }
                ), options: [
                    (.overlay, QreataL10n.tr("effects.cameraOverlay")),
                    (.left, QreataL10n.tr("effects.cameraLeft")),
                    (.right, QreataL10n.tr("effects.cameraRight"))
                ])
                if camera.layout != .overlay {
                    QreataLabeledSlider(QreataL10n.tr("effects.columnWidth"),
                        valueText: "\(Int(camera.columnWidth)) %",
                        value: Binding(get: { camera.columnWidth }, set: { value in update { $0.columnWidth = value } }),
                        in: 20...45, step: 1)
                } else {
                    HStack {
                        ForEach(Array([(15.0, 15.0, "rectangle.inset.topleft.filled"),
                                       (85.0, 15.0, "rectangle.inset.topright.filled"),
                                       (15.0, 85.0, "rectangle.inset.bottomleft.filled"),
                                       (85.0, 85.0, "rectangle.inset.bottomright.filled")].enumerated()), id: \.offset) { index, position in
                            Button { update(animated: true) { $0.x = position.0; $0.y = position.1 } } label: {
                                Image(systemName: position.2).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.qreataSecondary)
                            .accessibilityLabel(QreataL10n.tr("effects.cameraPosition.\(index)"))
                        }
                    }
                    Text(QreataL10n.tr("effects.dragCameraHint")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .qreataSectionCard()
        }
    }

    private func update(animated: Bool = false, _ change: (inout CameraLayer) -> Void) {
        guard var layer = viewModel.state.cameraLayer else { return }
        if appliesToCurrentSegment, let range = currentSegmentRange {
            var effective = layer
            if let existing = CameraLayerLogic.override(atSource: viewModel.playheadSource, in: layer) {
                effective.layout = existing.layout
                effective.x = existing.x
                effective.y = existing.y
                effective.size = existing.size
                effective.aspectRatio = existing.aspectRatio
                effective.columnWidth = existing.columnWidth
            }
            change(&effective)
            let override = CameraLayoutOverride(range: range, layout: effective.layout,
                                                x: effective.x, y: effective.y, size: effective.size,
                                                aspectRatio: effective.aspectRatio,
                                                columnWidth: effective.columnWidth)
            layer.layoutOverrides.removeAll { $0.range == range }
            layer.layoutOverrides.append(override)
        } else {
            change(&layer)
        }
        let next = CameraLayerLogic.clamp(layer)
        if animated {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                viewModel.setCameraLayer(next)
            }
        } else {
            viewModel.setCameraLayer(next)
        }
    }

    private var currentSegmentRange: TimeRange? {
        let t = viewModel.playheadSource
        guard let segment = viewModel.state.segments.first(where: { t >= $0.start && t <= $0.end }) else { return nil }
        return TimeRange(start: segment.start, end: segment.end)
    }

    private var segmentBindingDescription: String {
        guard let range = currentSegmentRange else { return QreataL10n.tr("effects.cameraLayoutNoSegment") }
        return String(format: QreataL10n.tr("effects.cameraLayoutSegmentFormat"), timeLabel(range.start), timeLabel(range.end))
    }

    private func timeLabel(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func effectiveCamera(_ base: CameraLayer) -> CameraLayer {
        guard appliesToCurrentSegment,
              let override = CameraLayerLogic.override(atSource: viewModel.playheadSource, in: base) else { return base }
        var camera = base
        camera.layout = override.layout
        camera.x = override.x
        camera.y = override.y
        camera.size = override.size
        camera.aspectRatio = override.aspectRatio
        camera.columnWidth = override.columnWidth
        return camera
    }
}
