import EditModel
import SwiftUI

/// "Курсор" effects-panel card: show/hide the recorded-cursor overlay, its size, and
/// whether clicks draw a fading highlight ring. All three read/write through
/// `viewModel.effectiveCursorLayer`/`setCursorLayer` — never `state.cursorLayer`
/// directly — so the controls always show a concrete value even for a project that's
/// never touched this card (old recordings included, where `cursorLayer == nil` still
/// means "cursor shown, default size, click highlight on").
struct CursorSection: View {
    @ObservedObject var viewModel: EditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.cursor"), icon: "cursorarrow")

            Toggle(QreataL10n.tr("effects.showCursor"), isOn: enabledBinding)

            if viewModel.effectiveCursorLayer.enabled {
                HStack {
                    Text(QreataL10n.tr("effects.size"))
                    QreataSlider(value: sizeBinding, in: CursorLayerLogic.sizeRange, step: 0.1)
                    Text(String(format: "%.1f", viewModel.effectiveCursorLayer.size))
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }

                Toggle(QreataL10n.tr("effects.clickHighlight"), isOn: clickHighlightBinding)

                Theme.Light.separator

                Toggle(isOn: autoZoomBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(QreataL10n.tr("effects.autoZoomOnClicks"))
                        Text(QreataL10n.tr("effects.autoZoomDescription"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.Light.textMuted)
                    }
                }
                .disabled(!viewModel.cursorTimeline.hasRecordedClicks)
                .help(viewModel.cursorTimeline.hasRecordedClicks
                      ? QreataL10n.tr("effects.autoZoomDescription")
                      : QreataL10n.tr("effects.noRecordedClicks"))

                if !viewModel.cursorTimeline.hasRecordedClicks {
                    Text(QreataL10n.tr("effects.noRecordedClicks"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.Light.textMuted)
                }
            }
        }
        .qreataSectionCard()
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.effectiveCursorLayer.enabled },
            set: { enabled in updateCursorLayer { $0.enabled = enabled } }
        )
    }

    private var sizeBinding: Binding<Double> {
        Binding(
            get: { viewModel.effectiveCursorLayer.size },
            set: { size in updateCursorLayer { $0.size = size } }
        )
    }

    private var clickHighlightBinding: Binding<Bool> {
        Binding(
            get: { viewModel.effectiveCursorLayer.clickHighlight },
            set: { enabled in updateCursorLayer { $0.clickHighlight = enabled } }
        )
    }

    private var autoZoomBinding: Binding<Bool> {
        Binding(
            get: { viewModel.effectiveCursorLayer.autoZoomOnClicks },
            set: { viewModel.setAutoZoomOnClicks($0) }
        )
    }

    private func updateCursorLayer(_ mutate: (inout CursorLayer) -> Void) {
        var layer = viewModel.effectiveCursorLayer
        mutate(&layer)
        viewModel.setCursorLayer(layer)
    }
}
