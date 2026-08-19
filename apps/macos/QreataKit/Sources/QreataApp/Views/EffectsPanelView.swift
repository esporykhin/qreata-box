import EditModel
import SwiftUI

/// Right-panel editor surface: a flat two-tab segmented control ("Эффекты" /
/// "Транскрипт") over two independently-scrolling panes. Splitting transcription onto
/// its own tab (previously just another card at the bottom of the effects list) gives
/// it room to breathe — the segment list no longer has to compete with every other
/// effects card for vertical space, and it's no longer buried at the bottom of a long
/// scroll. Thin assembly only; the "Экспорт" action lives in the top toolbar
/// (`EditorToolbar`), not this panel.
public struct EffectsPanelView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var transcription: TranscriptionViewModel
    let player: PlayerController

    @State private var selectedTab: EditorPanelTab

    /// `initialTab` defaults to `.effects` (production behavior, unchanged) — the
    /// non-default overload exists purely so tests/snapshots can render the
    /// "Транскрипт" tab directly without needing to simulate a real AppKit click on a
    /// `.buttonStyle(.plain)` `EditorPanelTabBar` button, which (unlike a native
    /// `Picker`/`Toggle`) has no real `NSButton` behind it to `performClick(_:)` on.
    public init(viewModel: EditorViewModel, transcription: TranscriptionViewModel, player: PlayerController,
                initialTab: EditorPanelTab = .effects) {
        self.viewModel = viewModel
        self.transcription = transcription
        self.player = player
        _selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            EditorPanelTabBar(selection: $selectedTab)

            switch selectedTab {
            case .effects:
                effectsTab
            case .transcript:
                transcriptTab
            }
        }
        .frame(minWidth: 240, maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.editorBackground)
    }

    private var effectsTab: some View {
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.md)
        }
    }

    private var transcriptTab: some View {
        ScrollView {
            TranscriptionSection(transcription: transcription, editor: viewModel, player: player)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.md)
        }
    }
}

/// Flat, accent-underlined segmented control for switching between the panel's two
/// tabs — deliberately NOT the native `.pickerStyle(.segmented)` control used elsewhere
/// in the effects cards, since those render as filled pill segments (fine for a handful
/// of short options inside a card) while this sits directly under the panel's top edge
/// and reads better as two flat, equal-width labels with an accent underline on the
/// active one — flat fill, `Theme.accent` (#F43F5E), no gradients, per the web canon.
private struct EditorPanelTabBar: View {
    @Binding var selection: EditorPanelTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(EditorPanelTab.allCases) { tab in
                Button {
                    selection = tab
                } label: {
                    Text(tab.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selection == tab ? Theme.accent : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(selection == tab ? Theme.accent : .clear)
                        .frame(height: 2)
                }
            }
        }
        .background(Theme.editorBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }
}
