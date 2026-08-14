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

    private static let autosaveInterval: Duration = .seconds(2)

    public init(viewModel: EditorViewModel, player: PlayerController) {
        self.viewModel = viewModel
        self.player = player
        _exportViewModel = StateObject(wrappedValue: ExportViewModel(editor: viewModel, exporter: Exporter()))
        _transcriptionViewModel = StateObject(wrappedValue: TranscriptionViewModel(
            projectURL: viewModel.projectURL, manifest: viewModel.manifest))
    }

    public var body: some View {
        VStack(spacing: 0) {
            EditorToolbar(viewModel: viewModel, exportViewModel: exportViewModel)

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
            ExportSheetView(viewModel: exportViewModel)
        }
    }

    private var exportSheetIsPresented: Binding<Bool> {
        Binding(
            get: { exportViewModel.phase != .idle },
            set: { presented in if !presented { exportViewModel.dismiss() } }
        )
    }
}

/// Loads the project referenced by a URL into an `EditorViewModel` + `PlayerController`
/// pair before handing off to `EditorWindowView`. This is the seam the editor
/// `WindowGroup` opens through — construction can fail (missing/corrupt project), so it
/// happens once in `onAppear` rather than in a throwing `View` initializer.
struct EditorWindowLoaderView: View {
    let projectURL: URL

    @State private var viewModel: EditorViewModel?
    @State private var player: PlayerController?
    @State private var loadErrorMessage: String?

    var body: some View {
        Group {
            if let viewModel, let player {
                EditorWindowView(viewModel: viewModel, player: player)
            } else if let loadErrorMessage {
                Text(loadErrorMessage)
                    .foregroundStyle(.white)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.editorBackground)
            } else {
                ProgressView()
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.editorBackground)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
    }

    private func load() {
        guard viewModel == nil, loadErrorMessage == nil else { return }
        Task { @MainActor in
            let store = ProjectStore()
            do {
                let vm = try EditorViewModel(projectURL: projectURL, store: store)
                let manifest = vm.manifest
                let screenURL = store.mediaURL(in: projectURL, file: manifest.screenFile)
                let screenPlayback = try await ScreenPlaybackAssetBuilder.build(projectURL: projectURL,
                                                                                manifest: manifest)
                let cameraURL = manifest.cameraFile.map { store.mediaURL(in: projectURL, file: $0) }
                let micURL = manifest.micFile.map { store.mediaURL(in: projectURL, file: $0) }
                let controller = PlayerController(viewModel: vm, screenURL: screenURL,
                                                  screenAsset: screenPlayback.asset,
                                                  screenLeadInOverride: screenPlayback.leadIn,
                                                  cameraURL: cameraURL, micURL: micURL,
                                                  screenStartHostTime: manifest.screenStartHostTime,
                                                  cameraStartHostTime: manifest.cameraStartHostTime,
                                                  micStartHostTime: manifest.micStartHostTime,
                                                  sessionStartHostTime: manifest.sessionStartHostTime)
                viewModel = vm
                player = controller
            } catch {
                loadErrorMessage = "Не удалось открыть проект: \(error.localizedDescription)"
            }
        }
    }
}
