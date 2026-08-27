import EditModel
import SwiftUI

/// "Видео" effects-panel card: padding and corner-radius controls for the recorded
/// video frame. Split out of `EffectsPanelView` — bindings/actions moved verbatim, only
/// wrapped in the new card styling.
struct VideoSection: View {
    @ObservedObject var viewModel: EditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.video"), icon: "rectangle.dashed")

            HStack {
                Text(QreataL10n.tr("effects.padding"))
                QreataSlider(value: Binding(
                    get: { viewModel.state.videoPadding },
                    set: { viewModel.setPadding($0) }
                ), in: 0...100, step: 4)
                Text("\(Int(viewModel.state.videoPadding))")
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
            HStack {
                Text(QreataL10n.tr("effects.cornerRadius"))
                QreataSlider(value: Binding(
                    get: { viewModel.state.videoBorderRadius },
                    set: { viewModel.setRadius($0) }
                ), in: 0...48, step: 2)
                Text("\(Int(viewModel.state.videoBorderRadius))")
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
        }
        .qreataSectionCard()
    }
}
