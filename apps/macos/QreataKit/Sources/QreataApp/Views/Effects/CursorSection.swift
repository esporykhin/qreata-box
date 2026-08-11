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
            Theme.sectionHeader("Курсор", icon: "cursorarrow")

            Toggle("Показывать", isOn: enabledBinding)

            if viewModel.effectiveCursorLayer.enabled {
                HStack {
                    Text("Размер")
                    Slider(value: sizeBinding, in: CursorLayerLogic.sizeRange, step: 0.1)
                    Text(String(format: "%.1f", viewModel.effectiveCursorLayer.size))
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }

                Toggle("Подсветка кликов", isOn: clickHighlightBinding)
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

    private func updateCursorLayer(_ mutate: (inout CursorLayer) -> Void) {
        var layer = viewModel.effectiveCursorLayer
        mutate(&layer)
        viewModel.setCursorLayer(layer)
    }
}
