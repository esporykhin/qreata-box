import EditModel
import Recorder
import RenderEngine
import SwiftUI
import Transcription

/// Editor window content: layered preview, transport bar, and segment/zoom timeline on
/// the left; the effects panel (background/video/zoom/camera/transcription/export)
/// docked on the right. Autosaves the edit state every 2 seconds while open, and once
/// more when it disappears.
public struct EditorWindowView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    /// Owned here (not `EffectsPanelView`) so it survives the effects panel's own
    /// re-renders, and so `EditorWindowView` can also drive `ExportSheetView` from it.
    @StateObject private var exportViewModel: ExportViewModel
    /// Also owned here for the same reason. Started once, in `.task` below — background
    /// transcription must not block the editor from opening (see the
    /// `TranscriptionViewModel` doc comment).
    @StateObject private var transcriptionViewModel: TranscriptionViewModel
    /// Drives the export sheet's «Загрузить на Google Диск» step — passed through
    /// unmodified to `ExportSheetView`.
    @ObservedObject var driveController: GoogleDriveController
    /// `false` once the trial has expired with no active license — editing itself is never
    /// gated, only starting an export. Drives the export sheet's blocked-message display;
    /// the actual gate decision at tap time goes through `checkExportAllowed` instead, so a
    /// trial that expired since this view last rendered still blocks the export.
    let isExportAllowed: Bool
    /// Re-checked (not the cached `isExportAllowed`) at the moment «Экспорт» is tapped, via
    /// `LicenseController.gateAllowed()`, so a trial that expired mid-session is caught
    /// immediately instead of waiting for this view to re-render.
    let checkExportAllowed: () -> Bool
    let onLicenseRequired: () -> Void
    /// Opens the settings sheet on the «Аккаунты» tab — wired to the export sheet's
    /// «Открыть настройки» button when Google Drive isn't connected yet.
    let onOpenDriveSettings: () -> Void
    /// Set instead of calling `exportViewModel.start()` when a tap on «Экспорт» lands while
    /// `isExportAllowed` is `false` — shows the blocked message in the export sheet instead
    /// of starting an export. Reset whenever the sheet is dismissed.
    @State private var exportBlocked = false

    private static let autosaveInterval: Duration = .seconds(2)

    public init(viewModel: EditorViewModel, player: PlayerController,
                driveController: GoogleDriveController,
                isExportAllowed: Bool = true, checkExportAllowed: @escaping () -> Bool = { true },
                onLicenseRequired: @escaping () -> Void = {}, onOpenDriveSettings: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.player = player
        self.driveController = driveController
        self.isExportAllowed = isExportAllowed
        self.checkExportAllowed = checkExportAllowed
        self.onLicenseRequired = onLicenseRequired
        self.onOpenDriveSettings = onOpenDriveSettings
        _exportViewModel = StateObject(wrappedValue: ExportViewModel(editor: viewModel, exporter: Exporter()))
        _transcriptionViewModel = StateObject(wrappedValue: TranscriptionViewModel(
            projectURL: viewModel.projectURL, manifest: viewModel.manifest))
    }

    public var body: some View {
        VStack(spacing: 0) {
            EditorToolbar(viewModel: viewModel, exportViewModel: exportViewModel,
                         checkExportAllowed: checkExportAllowed, onExportBlocked: { exportBlocked = true })

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ZStack {
                        Theme.canvasBackground

                        PreviewPlayerView(viewModel: viewModel, player: player)
                            .frame(minWidth: 480, minHeight: 270)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                                    .stroke(Theme.hairline, lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.35), radius: 20)
                            .padding(28)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) {
                        TransportBar(viewModel: viewModel, player: player)
                            .padding(.bottom, Theme.Spacing.lg)
                    }

                    TimelineView(viewModel: viewModel, player: player)
                }
                .background(Theme.editorBackground)

                EffectsPanelView(viewModel: viewModel, transcription: transcriptionViewModel, player: player)
                    .frame(width: 340)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(Theme.editorBackground)
        .preferredColorScheme(.dark)
        .task {
            transcriptionViewModel.start()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.autosaveInterval)
                try? viewModel.saveIfNeeded()
            }
        }
        .onDisappear {
            try? viewModel.saveIfNeeded()
        }
        .sheet(isPresented: exportSheetIsPresented) {
            ExportSheetView(viewModel: exportViewModel, driveController: driveController,
                            isExportAllowed: isExportAllowed,
                            onLicenseRequired: onLicenseRequired,
                            onOpenDriveSettings: onOpenDriveSettings)
        }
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
