import EditModel
import AVFoundation
import Recorder
import RenderEngine
import SwiftUI
import Transcription

/// Editor window content — Tella-style shell: a left tool rail (`EditorToolRail`), an
/// optional contextual panel (`EffectsPanelView`, 300pt, keyed by the selected
/// `EditorTool`) between the rail and the preview, the layered preview + transport row +
/// segment/zoom timeline in the center, and a closable right script panel
/// (`ScriptPanelView`, 280pt) carrying the readable transcript. The old unified top bar
/// (project name/undo/redo/«Экспорт», formerly `EditorToolbar`) is gone from this view —
/// those controls now render in `MainTopBar` while `.editor` is active, fed by
/// `model.editorViewModel`/`model.editorExportViewModel` (see `syncTopBarContext`).
/// Autosaves the edit state every 2 seconds while open, and once more when it disappears.
public struct EditorWindowView: View {
    /// Written to (never observed) — publishes `viewModel`/`exportViewModel` up for
    /// `MainTopBar` to render undo/redo/«Экспорт» from a sibling view in the tree; see
    /// `MainWindowModel`'s doc comment on `editorViewModel`. A plain reference, not
    /// `@ObservedObject`, since this view never re-renders off `model`'s own published
    /// properties (e.g. `model.sheet`) — only off its own `viewModel`/`exportViewModel`.
    let model: MainWindowModel
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    /// Owned here (not `EffectsPanelView`) so it survives the effects panel's own
    /// re-renders, and so `EditorWindowView` can also drive `ExportSheetView` from it —
    /// and publish it to `model.editorExportViewModel` for `MainTopBar`.
    @StateObject private var exportViewModel: ExportViewModel
    /// Also owned here for the same reason. Started once, in `.task` below — background
    /// transcription must not block the editor from opening (see the
    /// `TranscriptionViewModel` doc comment).
    @StateObject private var transcriptionViewModel: TranscriptionViewModel
    /// Owned here (not `TimelineView`) so the cut panel's silence detection and the
    /// waveform lane share the same decoded-`mic.m4a`-samples cache instead of each
    /// reading the file separately — see `MicSampleReaderLive`'s own doc comment.
    @StateObject private var micSampleReader = MicSampleReaderLive()
    /// Drives the export sheet's «Загрузить на Google Диск» step — passed through
    /// unmodified to `ExportSheetView`.
    @ObservedObject var driveController: GoogleDriveController
    /// `false` once the trial has expired with no active license — editing itself is never
    /// gated, only starting an export. Drives the export sheet's blocked-message display;
    /// the actual gate decision at tap time goes through `checkExportAllowed` instead, so a
    /// trial that expired since this view last rendered still blocks the export.
    let isExportAllowed: Bool
    /// Re-checked (not the cached `isExportAllowed`) at the moment «Экспорт» is tapped —
    /// from `MainTopBar` now, not a button in this view — via `LicenseController.gateAllowed()`,
    /// so a trial that expired mid-session is caught immediately. Published to
    /// `model.editorCheckExportAllowed` (see `syncTopBarContext`).
    let checkExportAllowed: () -> Bool
    let onLicenseRequired: () -> Void
    /// Opens the settings sheet on the «Аккаунты» tab — wired to the export sheet's
    /// «Открыть настройки» button when Google Drive isn't connected yet.
    let onOpenDriveSettings: () -> Void
    /// Set instead of calling `exportViewModel.start()` when «Экспорт» is tapped (in
    /// `MainTopBar`) while `isExportAllowed` is `false` — shows the blocked message in
    /// the export sheet instead of starting an export. Reset whenever the sheet is
    /// dismissed. Reached from `MainTopBar` via `model.editorOnExportBlocked`.
    @State private var exportBlocked = false

    /// Which rail tool's contextual panel is open — `nil` closes the panel entirely.
    /// Seeded from `initialTool` (normally `nil`, so the panel starts closed like
    /// before) — that hook only exists so `ThemeSmokeSnapshotTests` can render the
    /// contextual panel + script panel open together without driving a real tap.
    @State private var selectedTool: EditorTool?
    /// Selected segment — shared between `TimelineView` (tap-to-select, delete-key
    /// shortcut) and the transport row's «Удалить» button.
    @State private var selectedSegmentID: String?
    /// Shift-drag selection on the ruler for Replace Take, expressed in edited time.
    @State private var selectedReplaceRange: TimeRange?
    @State private var selectedTrack: EditorTrackSelection = .all
    @State private var voiceoverRange: TimeRange?
    @State private var showingVoiceover = false
    /// Timeline zoom factor (1–4), driven by the transport row's slider.
    @State private var timelineScale: CGFloat = 1
    /// `false` hides the right script panel; the preview's own toggle button reopens it.
    @State private var isScriptPanelOpen = true

    private static let autosaveInterval: Duration = .seconds(2)
    private static let contextualPanelWidth: CGFloat = 320
    private static let scriptPanelWidth: CGFloat = 320

    public init(model: MainWindowModel, viewModel: EditorViewModel, player: PlayerController,
                driveController: GoogleDriveController,
                isExportAllowed: Bool = true, checkExportAllowed: @escaping () -> Bool = { true },
                onLicenseRequired: @escaping () -> Void = {}, onOpenDriveSettings: @escaping () -> Void = {},
                initialTool: EditorTool? = nil) {
        self.model = model
        self.viewModel = viewModel
        self.player = player
        self.driveController = driveController
        self.isExportAllowed = isExportAllowed
        self.checkExportAllowed = checkExportAllowed
        self.onLicenseRequired = onLicenseRequired
        self.onOpenDriveSettings = onOpenDriveSettings
        _selectedTool = State(initialValue: initialTool)
        _exportViewModel = StateObject(wrappedValue: ExportViewModel(editor: viewModel, exporter: Exporter(),
            onCompleted: { UsageMeasurement.shared.record(.firstExport) }))
        _transcriptionViewModel = StateObject(wrappedValue: TranscriptionViewModel(
            projectURL: viewModel.projectURL, manifest: viewModel.manifest,
            microphoneURL: viewModel.microphonePlaybackURL))
    }

    public var body: some View {
        GeometryReader { proxy in
            let compactPanelWidth: CGFloat = proxy.size.width < 1_100 ? 280 : Self.contextualPanelWidth
            let scriptVisible = isScriptPanelOpen
                && (proxy.size.width >= 1_180 || (selectedTool == nil && proxy.size.width >= 920))

            HStack(spacing: 0) {
                EditorToolRail(tools: availableTools, selection: $selectedTool)

                if let selectedTool {
                    contextualPanel(for: selectedTool)
                        .frame(width: compactPanelWidth)
                }

                centerColumn(showScriptToggle: !scriptVisible)

                if scriptVisible {
                    ScriptPanelView(transcription: transcriptionViewModel, editor: viewModel, player: player,
                                     onClose: { isScriptPanelOpen = false })
                        .frame(width: proxy.size.width < 1_300 ? 280 : Self.scriptPanelWidth)
                }
            }
        }
        .background(Theme.Light.background)
        .task {
            transcriptionViewModel.start()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.autosaveInterval)
                try? viewModel.saveIfNeeded()
            }
        }
        .onChange(of: selectedTool) { _, tool in
            viewModel.showPrivacyEditor = tool == .privacy
            if tool != .privacy { viewModel.isCreatingPrivacy = false; viewModel.privacyDraft = nil }
        }
        .onChange(of: viewModel.showPrivacyEditor) { _, visible in
            if visible { selectedTool = .privacy }
        }
        .onChange(of: viewModel.privacyDraft) { _, _ in player.refreshPrivacyRegions() }
        .onAppear {
            syncTopBarContext()
        }
        .onChange(of: viewModel.state) { oldState, newState in
            if oldState.privacyRegions != newState.privacyRegions { player.refreshPrivacyRegions() }
            if oldState.screenFreezeRanges != newState.screenFreezeRanges || oldState.trackMediaEdits != newState.trackMediaEdits {
                Task { await player.rebuildScreenForFreezes() }
            }
            let timingChanged = oldState.segments.count != newState.segments.count ||
                zip(oldState.segments, newState.segments).contains { pair in
                    pair.0.id != pair.1.id || pair.0.start != pair.1.start ||
                        pair.0.end != pair.1.end || pair.0.speed != pair.1.speed
                }
            if timingChanged {
                let previousSource = Timeline.sourceTime(forEdited: viewModel.playheadEdited,
                                                         in: oldState.segments)
                let newPosition = Timeline.editedTime(forSource: previousSource,
                                                      in: newState.segments)
                let wasPlaying = player.isPlaying
                if wasPlaying { player.pause() }
                player.seek(toEdited: newPosition)
                if wasPlaying { player.play() }
            }
            syncTopBarContext()
        }
        .onChange(of: exportViewModel.phase) { _, phase in
            if case .exporting = phase { player.pause() }
            syncTopBarContext()
        }
        .onDisappear {
            try? viewModel.saveIfNeeded()
            clearTopBarContextIfOwn()
        }
        .sheet(isPresented: $showingVoiceover) {
            if let range = voiceoverRange { VoiceoverSheet(viewModel: viewModel, range: range) }
        }
        .sheet(isPresented: exportSheetIsPresented) {
            ExportSheetView(viewModel: exportViewModel, driveController: driveController,
                            isExportAllowed: isExportAllowed,
                            onLicenseRequired: onLicenseRequired,
                            onOpenDriveSettings: onOpenDriveSettings)
        }
    }

    // MARK: - Center column (preview + transport row + timeline)

    private func centerColumn(showScriptToggle: Bool) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Theme.Light.canvas

                PreviewPlayerView(viewModel: viewModel, player: player,
                                  transcript: currentTranscript,
                                  isExporting: isExporting)
                    .frame(minWidth: 260, minHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                            .stroke(Theme.Light.line, lineWidth: 1)
                    )
                    .shadow(color: Theme.Light.Shadow.level2, radius: 16, y: 8)
                    .padding(Theme.Spacing.lg)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                if showScriptToggle {
                    scriptPanelToggle
                        .padding(Theme.Spacing.md)
                }
            }

            TransportBar(viewModel: viewModel, player: player,
                        selectedSegmentID: $selectedSegmentID,
                        selectedReplaceRange: $selectedReplaceRange,
                        canReplaceSelection: selectedSourceRange != nil,
                        onReplaceSelection: replaceSelectedTake,
                        selectedTrack: $selectedTrack,
                        onReplaceVideo: { if let range = selectedSourceRange { player.pause(); model.editorOnReplaceVideo(range) } },
                        onRecordVoice: { if let range = selectedSourceRange { player.pause(); voiceoverRange = range; showingVoiceover = true } },
                        timelineScale: $timelineScale)

            TimelineView(viewModel: viewModel, player: player, transcription: transcriptionViewModel,
                        micSampleReader: micSampleReader,
                        selectedSegmentID: $selectedSegmentID,
                        selectedReplaceRange: $selectedReplaceRange,
                        selectedTrack: $selectedTrack,
                        timelineScale: $timelineScale)
        }
        .background(Theme.Light.background)
    }

    private var isExporting: Bool {
        if case .exporting = exportViewModel.phase { return true }
        return false
    }

    private var resolvedReplaceSelection: ReplaceTakeSelection? {
        guard let selectedReplaceRange else { return nil }
        return ReplaceTakeSelectionResolver.resolve(editedRange: selectedReplaceRange,
                                                    segments: viewModel.state.segments)
    }

    private var selectedSourceRange: TimeRange? {
        if selectedReplaceRange != nil { return resolvedReplaceSelection?.sourceRange }
        guard let segment = viewModel.state.segments.first(where: { $0.id == selectedSegmentID }) else { return nil }
        return TimeRange(start: segment.start, end: segment.end)
    }

    private var currentTranscript: Transcript? {
        if case .done(let transcript) = transcriptionViewModel.phase { return transcript }
        return nil
    }

    private func replaceSelectedTake() {
        guard let range = selectedSourceRange else { return }
        player.pause()
        model.editorOnReplaceTake(range)
    }

    private var scriptPanelToggle: some View {
        Button {
            isScriptPanelOpen = true
        } label: {
            Image(systemName: "text.bubble")
        }
        .buttonStyle(.qreataCircularSecondary)
        .help(QreataL10n.tr("editor.showScript"))
    }

    // MARK: - Contextual panel (left rail's selected tool)

    private var availableTools: [EditorTool] {
        EditorTool.available(hasCamera: viewModel.manifest.cameraFile != nil
                                || viewModel.manifest.hasChunkTimeline(for: .camera),
                              hasCursor: viewModel.manifest.cursorFile != nil,
                              hasMic: viewModel.manifest.micFile != nil
                                || viewModel.manifest.hasChunkTimeline(for: .microphone))
    }

    private func contextualPanel(for tool: EditorTool) -> some View {
        VStack(spacing: 0) {
            QreataPanelHeader(title: tool.title, onClose: { selectedTool = nil })

            Rectangle().fill(Theme.Light.line).frame(height: 1)

            EffectsPanelView(viewModel: viewModel, tool: tool, player: player,
                            transcription: transcriptionViewModel, micSampleReader: micSampleReader)
        }
        .background(Theme.Light.surface)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.Light.line).frame(width: 1)
        }
    }

    // MARK: - Top-bar context publishing (see `MainWindowModel.editorViewModel`)

    private func syncTopBarContext() {
        model.editorViewModel = viewModel
        model.editorExportViewModel = exportViewModel
        model.editorCheckExportAllowed = checkExportAllowed
        model.editorOnExportBlocked = { exportBlocked = true }
    }

    /// Mirrors `EditorScreenView.clearTeardownIfOwn`: only clears when the model has
    /// already navigated off `.editor` — a fast re-navigation into a different (or the
    /// same) project has already published its own newer context, which must not be
    /// clobbered here.
    private func clearTopBarContextIfOwn() {
        if case .editor = model.screen {
            return
        }
        model.editorViewModel = nil
        model.editorExportViewModel = nil
    }

    private var exportSheetIsPresented: Binding<Bool> {
        Binding(
            get: { exportViewModel.phase != .idle || exportBlocked },
            set: { presented in
                if !presented {
                    exportViewModel.dismiss()
                    exportBlocked = false
                }
            }
        )
    }
}
