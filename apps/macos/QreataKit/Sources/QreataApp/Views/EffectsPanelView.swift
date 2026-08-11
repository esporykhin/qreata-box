import EditModel
import SwiftUI

/// Right-panel effects editor: background, video framing, zoom regions, and camera
/// bubble — each a self-contained card in `Views/Effects/`. Thin assembly only; the
/// "Экспорт" action now lives in the top toolbar (`EditorToolbar`), not this panel.
public struct EffectsPanelView: View {
    @ObservedObject var viewModel: EditorViewModel

    public init(viewModel: EditorViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                BackgroundSection(viewModel: viewModel)
                VideoSection(viewModel: viewModel)
                ZoomSection(viewModel: viewModel)
                if viewModel.manifest.cameraFile != nil {
                    CameraSection(viewModel: viewModel)
                }
                if viewModel.manifest.cursorFile != nil {
                    CursorSection(viewModel: viewModel)
                }
            }
            .padding(Theme.Spacing.md)
        }
        .frame(minWidth: 240)
        .background(Theme.editorBackground)
    }
}
