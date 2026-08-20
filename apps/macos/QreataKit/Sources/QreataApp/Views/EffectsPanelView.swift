import EditModel
import SwiftUI

/// Contextual-panel content for the editor shell's left rail: which cards render
/// depends on the selected `EditorTool` — `.layout` shows `VideoSection` +
/// `BackgroundSection`, `.zoom` shows `ZoomSection`, `.style` shows `CameraSection`,
/// `.cursor` shows `CursorSection`, `.cut` shows a placeholder card (silences/fillers
/// cleanup lands in Task 5) plus Разделить/Удалить hint text, `.audio` shows a mic
/// info card (volume isn't editable yet). Replaces the old flat "Эффекты"/"Транскрипт"
/// two-tab layout — transcription now lives in its own `ScriptPanelView` on the right,
/// not a tab here. Thin content switch only; the "Экспорт" action lives in the top bar.
struct EffectsPanelView: View {
    @ObservedObject var viewModel: EditorViewModel
    let tool: EditorTool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.md)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Light.sidebar)
    }

    @ViewBuilder
    private var content: some View {
        switch tool {
        case .cut:
            cutPlaceholder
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

    /// `.cut` placeholder: silences/fillers auto-cleanup (Task 5) isn't wired up yet —
    /// this names what's coming and points at the transport row's Разделить/Удалить for
    /// manual cutting in the meantime.
    private var cutPlaceholder: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader("Обрезка", icon: "scissors")
            Text("Скоро: уборка молчаний и слов-паразитов")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.Light.textPrimary)
            Text("Пока режьте вручную: «Разделить» на плейхеде создаёт границу, «Удалить» убирает выделенный сегмент — обе кнопки на панели воспроизведения под превью.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .qreataSectionCard()
    }

    /// `.audio` v1 placeholder: reports whether the project has a mic track — volume
    /// controls aren't editable yet per the brief.
    private var audioInfo: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader("Аудио", icon: "waveform")
            if viewModel.manifest.micFile != nil {
                Text("Микрофон записан вместе с видео")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("В этом проекте нет дорожки микрофона")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .qreataSectionCard()
    }
}
