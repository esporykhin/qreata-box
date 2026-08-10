import EditModel
import Recorder
import RenderEngine
import SwiftUI

/// Editor window content: layered preview, transport bar, and segment/zoom timeline on
/// the left; the effects panel (background/video/zoom/camera/export) docked on the
/// right. Autosaves the edit state every 2 seconds while open, and once more when it
/// disappears.
public struct EditorWindowView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    /// Owned here (not `EffectsPanelView`) so it survives the effects panel's own
    /// re-renders, and so `EditorWindowView` can also drive `ExportSheetView` from it.
    @StateObject private var exportViewModel: ExportViewModel

    private static let autosaveInterval: Duration = .seconds(2)

    public init(viewModel: EditorViewModel, player: PlayerController) {
        self.viewModel = viewModel
        self.player = player
        _exportViewModel = StateObject(wrappedValue: ExportViewModel(editor: viewModel, exporter: Exporter()))
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ZStack {
                    Theme.editorBackground

                    PreviewPlayerView(viewModel: viewModel, player: player)
                        .frame(minWidth: 480, minHeight: 270)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                                .stroke(Theme.hairline, lineWidth: 1)
                        )
                        .padding(28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    transportBar
                        .padding(.bottom, Theme.Spacing.lg)
                }

                TimelineView(viewModel: viewModel, player: player)
            }
            .background(Theme.editorBackground)

            EffectsPanelView(viewModel: viewModel, exportViewModel: exportViewModel)
                .frame(width: 300)
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(Theme.editorBackground)
        .preferredColorScheme(.dark)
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

    /// Floating pill transport control anchored under the preview: circular accent
    /// play/pause button plus a monospaced elapsed/total time readout.
    private var transportBar: some View {
        HStack(spacing: 14) {
            Button {
                if player.isPlaying {
                    player.pause()
                } else {
                    player.play()
                }
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.qreataCircularAccent)
            .keyboardShortcut(.space, modifiers: [])

            Text("\(formatTime(viewModel.playheadEdited)) / \(formatTime(viewModel.editedDuration))")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(Theme.elevatedSurface)
                .overlay(Capsule(style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        )
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let total = Int(clamped.rounded(.down))
        return String(format: "%02d:%02d", total / 60, total % 60)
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
        let store = ProjectStore()
        do {
            let vm = try EditorViewModel(projectURL: projectURL, store: store)
            let manifest = vm.manifest
            let screenURL = store.mediaURL(in: projectURL, file: manifest.screenFile)
            let cameraURL = manifest.cameraFile.map { store.mediaURL(in: projectURL, file: $0) }
            let micURL = manifest.micFile.map { store.mediaURL(in: projectURL, file: $0) }
            let controller = PlayerController(viewModel: vm, screenURL: screenURL, cameraURL: cameraURL,
                                              micURL: micURL,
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
