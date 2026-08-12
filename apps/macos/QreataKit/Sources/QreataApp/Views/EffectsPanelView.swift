import EditModel
import SwiftUI

/// Right-panel effects editor: background, video framing, zoom regions, camera bubble,
/// and transcription — each a self-contained card in `Views/Effects/`. Thin assembly
/// only; the "Экспорт" action now lives in the top toolbar (`EditorToolbar`), not this
/// panel.
public struct EffectsPanelView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var transcription: TranscriptionViewModel
    let player: PlayerController

    public init(viewModel: EditorViewModel, transcription: TranscriptionViewModel, player: PlayerController) {
        self.viewModel = viewModel
        self.transcription = transcription
        self.player = player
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
                TranscriptionSection(transcription: transcription, player: player)
            }
            .padding(Theme.Spacing.md)
        }
        .frame(minWidth: 240)
        .background(Theme.editorBackground)
    }
}
