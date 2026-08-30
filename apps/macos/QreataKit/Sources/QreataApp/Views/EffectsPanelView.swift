import EditModel
import SwiftUI
import Transcription

/// Contextual-panel content for the editor shell's left rail: which cards render
/// depends on the selected `EditorTool` — `.layout` shows `VideoSection` +
/// `BackgroundSection`, `.zoom` shows `ZoomSection`, `.style` shows `CameraSection`,
/// `.cursor` shows `CursorSection`, `.cut` shows `CutSection` (one-click silence/filler-
/// word cleanup) plus Разделить/Удалить hint text, `.audio` shows independent system/mic
/// gain and mute controls. Replaces the old flat "Эффекты"/"Транскрипт" two-tab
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

    /// Independent, non-destructive system/microphone controls. Both bindings update the
    /// live players immediately and persist through the same undoable EditState used by
    /// export, so preview and the resulting file cannot silently diverge.
    private var audioInfo: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.audio"), icon: "waveform")
            audioTrack(title: QreataL10n.tr("effects.systemAudio"), icon: "speaker.wave.2.fill",
                       available: hasSystemAudio, muted: systemMutedBinding, gain: systemGainBinding)
            Theme.Light.separator
            audioTrack(title: QreataL10n.tr("effects.microphone"), icon: "mic.fill",
                       available: hasMicrophone, muted: microphoneMutedBinding, gain: microphoneGainBinding)
        }
        .qreataSectionCard()
    }

    private func audioTrack(title: String, icon: String, available: Bool,
                            muted: Binding<Bool>, gain: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: icon)
                    .foregroundStyle(available ? Theme.Light.accent : Theme.Light.textMuted)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Toggle(QreataL10n.tr("effects.mute"), isOn: muted)
                    .fixedSize()
            }
            if available {
                HStack(spacing: Theme.Spacing.sm) {
                    Text(QreataL10n.tr("effects.volume"))
                        .font(.caption)
                        .foregroundStyle(Theme.Light.textMuted)
                    QreataSlider(value: gain, in: 0...2, step: 0.05)
                    Text("\(Int((gain.wrappedValue * 100).rounded()))%")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.Light.textMuted)
                        .frame(width: 44, alignment: .trailing)
                }
            } else {
                Text(QreataL10n.tr("effects.trackNotRecorded"))
                    .font(.caption)
                    .foregroundStyle(Theme.Light.textMuted)
            }
        }
        .disabled(!available)
    }

    private var hasSystemAudio: Bool {
        viewModel.manifest.hasChunkTimeline(for: .systemAudio)
            || !viewModel.manifest.hasChunkTimeline(for: .screen)
    }

    private var hasMicrophone: Bool {
        viewModel.manifest.micFile != nil || viewModel.manifest.hasChunkTimeline(for: .microphone)
    }

    private var systemMutedBinding: Binding<Bool> {
        audioBinding(\.systemMuted)
    }

    private var microphoneMutedBinding: Binding<Bool> {
        audioBinding(\.microphoneMuted)
    }

    private var systemGainBinding: Binding<Double> {
        audioBinding(\.systemGain)
    }

    private var microphoneGainBinding: Binding<Double> {
        audioBinding(\.microphoneGain)
    }

    private func audioBinding<Value>(_ keyPath: WritableKeyPath<AudioMixState, Value>) -> Binding<Value> {
        Binding(
            get: { viewModel.effectiveAudioMix[keyPath: keyPath] },
            set: { value in
                var mix = viewModel.effectiveAudioMix
                mix[keyPath: keyPath] = value
                viewModel.setAudioMix(mix)
            }
        )
    }
}
