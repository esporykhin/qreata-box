import Licensing
import Recorder
import RenderEngine
import SwiftUI

/// The main window's editor screen: loads the project at `projectURL` into an
/// `EditorViewModel` + `PlayerController` pair, then hands off to `EditorWindowView` — the
/// embedded-in-main-window replacement for the old `EditorWindowManager`/
/// `EditorWindowLoaderView` pair, which opened a separate scene-hosted `NSWindow` per
/// project. Construction can fail (missing/corrupt project), so it happens once in
/// `.task` rather than in a throwing `View` initializer, exactly like the loader this
/// replaces.
///
/// Registers `model.editorTeardown` once the load succeeds, so leaving `.editor` (the
/// "← Библиотека" button, or opening a different project) autosaves and stops playback
/// deterministically instead of relying on `PlayerController`'s `deinit` — SwiftUI view
/// teardown timing is ARC-dependent, not a hard guarantee. The hook is cleared on
/// `onDisappear` only if it's still this instance's own closure, so a fast re-navigation
/// that has already installed a newer hook is never clobbered.
struct EditorScreenView: View {
    @ObservedObject var model: MainWindowModel
    let projectURL: URL
    @ObservedObject var licenseController: LicenseController
    @ObservedObject var driveController: GoogleDriveController
    @ObservedObject var recorderViewModel: RecorderViewModel

    @State private var viewModel: EditorViewModel?
    @State private var player: PlayerController?
    @State private var loadErrorMessage: String?

    var body: some View {
        Group {
            if let viewModel, let player {
                EditorWindowView(model: model, viewModel: viewModel, player: player,
                                 driveController: driveController,
                                 isExportAllowed: licenseController.isActionAllowed,
                                 checkExportAllowed: { licenseController.gateAllowed() },
                                 onLicenseRequired: { model.sheet = .license },
                                 onOpenDriveSettings: { model.openSettingsAccountsTab() },
                                 initialTool: model.debugForcedInitialTool)
            } else if let loadErrorMessage {
                errorState(loadErrorMessage)
            } else {
                loadingState
            }
        }
        .task(id: projectURL) {
            await load()
        }
        .onDisappear {
            clearTeardownIfOwn()
        }
    }

    private var loadingState: some View {
        VStack(spacing: Theme.Spacing.md) {
            ProgressView()
            Text(QreataL10n.tr("editor.openingRecording"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.Light.textMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Light.background)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Text(message)
                .foregroundStyle(Theme.Light.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Spacing.lg)

            Button {
                model.go(to: .library)
            } label: {
                Text("← " + QreataL10n.tr("editor.backToLibrary"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Light.textPrimary.opacity(0.85))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Light.background)
    }

    private func load() async {
        guard viewModel == nil, loadErrorMessage == nil else { return }
        let store = ProjectStore()
        do {
            let vm = try EditorViewModel(projectURL: projectURL, store: store)
            let manifest = vm.manifest
            let screenURL = store.mediaURL(in: projectURL, file: manifest.screenFile)
            let screenPlayback = try await ScreenPlaybackAssetBuilder.build(projectURL: projectURL,
                                                                            manifest: manifest, freezeRanges: vm.state.screenFreezeRanges ?? [], trackEdits: vm.state.trackMediaEdits ?? [])
            let cameraURL = manifest.cameraFile.map { store.mediaURL(in: projectURL, file: $0) }
            let cameraAsset = try await MediaAssetBuilderLive.build(projectURL: projectURL, manifest: manifest,
                                                                     role: .camera, legacyFile: manifest.cameraFile)
            let micURL = try await MicrophoneTimelineMaterializer.url(projectURL: projectURL, manifest: manifest, trackEdits: vm.state.trackMediaEdits ?? [])
            vm.microphonePlaybackURL = micURL
            let controller = PlayerController(viewModel: vm, screenURL: screenURL,
                                              screenAsset: screenPlayback.asset,
                                              screenLeadInOverride: screenPlayback.leadIn,
                                              cameraURL: cameraURL, cameraAsset: cameraAsset, micURL: micURL,
                                              screenStartHostTime: manifest.screenStartHostTime,
                                              cameraStartHostTime: manifest.cameraStartHostTime,
                                              micStartHostTime: manifest.micStartHostTime,
                                              sessionStartHostTime: manifest.sessionStartHostTime)
            // The view may have already navigated away (a fast "← Библиотека" tap, or
            // jumping straight to a different project) while the asset build above was
            // suspended — installing the view model/player/teardown hook after that would
            // leave a stale teardown registered against a screen that's no longer showing
            // this project, so bail out without installing anything.
            guard !Task.isCancelled else { return }
            viewModel = vm
            player = controller
            installTeardown(viewModel: vm, player: controller)
            installAddClipAction()
            installReplaceTakeAction()
        } catch {
            loadErrorMessage = QreataL10n.format("editor.openFailed", error.localizedDescription)
        }
    }

    private func installTeardown(viewModel: EditorViewModel, player: PlayerController) {
        model.editorTeardown = { [weak viewModel, weak player] in
            try? viewModel?.saveIfNeeded()
            player?.shutdown()
        }
    }

    private func installAddClipAction() {
        model.editorOnAddClip = { [weak model, weak recorderViewModel] in
            guard let model, let recorderViewModel else { return }
            guard licenseController.gateAllowed() else {
                model.sheet = .license
                return
            }
            model.startAddingClip(to: projectURL, recorder: recorderViewModel)
        }
    }

    private func installReplaceTakeAction() {
        model.editorOnReplaceVideo = { [weak model, weak recorderViewModel] range in
            guard let model, let recorderViewModel else { return }
            guard licenseController.gateAllowed() else { model.sheet = .license; return }
            model.startReplacingTake(in: projectURL, sourceRange: range,
                                     recorder: recorderViewModel, videoOnly: true)
        }
        model.editorOnReplaceTake = { [weak model, weak recorderViewModel] sourceRange in
            guard let model, let recorderViewModel else { return }
            guard licenseController.gateAllowed() else {
                model.sheet = .license
                return
            }
            model.startReplacingTake(in: projectURL, sourceRange: sourceRange,
                                     recorder: recorderViewModel)
        }
    }

    /// Clears `model.editorTeardown` on disappear, once `model.go(to:)` has already run
    /// it while leaving `.editor` — a re-navigation into a different (or the same)
    /// project since then has already replaced the hook with its own, which must not be
    /// dropped here, so this only clears while the model is no longer on `.editor`.
    private func clearTeardownIfOwn() {
        if case .editor = model.screen {
            return
        }
        model.editorTeardown = nil
        model.editorOnAddClip = {}
        model.editorOnReplaceTake = { _ in }
        model.editorOnReplaceVideo = { _ in }
    }
}
