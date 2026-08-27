import EditModel
import SwiftUI
import Transcription

/// Contextual-panel content for the editor shell's left rail: which cards render
/// depends on the selected `EditorTool` — `.layout` shows `VideoSection` +
/// `BackgroundSection`, `.zoom` shows `ZoomSection`, `.style` shows `CameraSection`,
/// `.cursor` shows `CursorSection`, `.cut` shows `CutSection` (one-click silence/filler-
/// word cleanup) plus Разделить/Удалить hint text, `.audio` shows a mic info card
/// (volume isn't editable yet). Replaces the old flat "Эффекты"/"Транскрипт" two-tab
/// layout — transcription now lives in its own `ScriptPanelView` on the right, not a tab
/// here. Thin content switch only; the "Экспорт" action lives in the top bar.
struct EffectsPanelView: View {
    @ObservedObject var viewModel: EditorViewModel
    let tool: EditorTool
    /// Only actually read by `.cut` (`CutSection` needs `player.micLeadIn`,
    /// `transcription`'s transcript, and the shared `micSampleReader`) — threaded through
    /// unconditionally since `EditorWindowView` already owns all three regardless of
    /// which tool is selected.
    @ObservedObject var player: PlayerController
    @ObservedObject var transcription: TranscriptionViewModel
    @ObservedObject var micSampleReader: MicSampleReaderLive

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.md)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Light.background)
        .toggleStyle(.qreata)
        .foregroundStyle(Theme.Light.textPrimary)
    }

    @ViewBuilder
    private var content: some View {
        switch tool {
        case .cut:
            CutSection(viewModel: viewModel, player: player, transcription: transcription,
                      sampleReader: micSampleReader)
            manualCutHint
        case .layout:
            VideoSection(viewModel: viewModel)
            BackgroundSection(viewModel: viewModel)
        case .zoom:
            ZoomSection(viewModel: viewModel)
        case .style:
            CameraSection(viewModel: viewModel)
        case .cursor:
            CursorSection(viewModel: viewModel)
        case .audio:
            audioInfo
        }
    }

    /// Points at the transport row's Разделить/Удалить for manual cutting, alongside
    /// `CutSection`'s one-click automatic cleanup.
    private var manualCutHint: some View {
        Text(QreataL10n.tr("effects.manualCutHint"))
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.xs)
    }

    /// `.audio` v1 placeholder: reports whether the project has a mic track — volume
    /// controls aren't editable yet per the brief.
    private var audioInfo: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.audio"), icon: "waveform")
            if viewModel.manifest.micFile != nil {
                Text(QreataL10n.tr("effects.microphoneRecorded"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(QreataL10n.tr("effects.noMicrophoneTrack"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .qreataSectionCard()
    }
}
