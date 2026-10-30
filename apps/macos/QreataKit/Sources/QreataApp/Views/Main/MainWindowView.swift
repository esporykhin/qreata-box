import Licensing
import Recorder
import SwiftUI

/// Root view of the single main window: `MainTopBar` over a screen container that
/// cross-fades/scales between the library, record, and editor screens as `model.screen`
/// changes. The library screen renders `LibraryScreenView`, the record screen renders
/// `RecordScreenView` — the same recorder content that used to live in its own floating
/// panel, now embedded and swapped fully out of the view hierarchy (not just hidden)
/// whenever `model.screen` leaves `.record`, so its self-preview camera releases the same
/// way it did when that panel was hidden. The editor screen renders `EditorScreenView`,
/// which owns the async project load that used to live in the per-project
/// `EditorWindowManager`/`EditorWindowLoaderView` pair (both retired) and registers
/// `model.editorTeardown` for explicit save/stop on the way out.
struct MainWindowView: View {
    @ObservedObject var model: MainWindowModel
    @ObservedObject var recorderViewModel: RecorderViewModel
    @ObservedObject var licenseController: LicenseController
    @ObservedObject var driveController: GoogleDriveController
    let settings: AppSettings
    let directoryProvider: () -> URL
    var onDirectoryChange: (URL?) -> Void = { _ in }
    var onPrivacyChange: (CapturePrivacyPolicy) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var languageRefreshToken = UUID()

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                if showSidebar {
                    MainSidebar(model: model, licenseController: licenseController,
                                compact: proxy.size.width < 1_080)
                        .transition(.opacity)
                }
                VStack(spacing: 0) {
                    if case .library = model.screen {
                        UsageMeasurementBanner(usage: .shared)
                    }
                    if case .editor = model.screen {
                        MainTopBar(model: model, licenseController: licenseController, showWordmark: false)
                        Theme.Light.separator
                    }
                    ZStack {
                        screen(for: model.screen)
                            .id(screenIdentity(model.screen))
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: screenIdentity(model.screen))
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showSidebar)
        .background(Theme.Light.background)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(languageRefreshToken)
        .onReceive(NotificationCenter.default.publisher(for: QreataL10n.languageDidChangeNotification)) { _ in
            languageRefreshToken = UUID()
        }
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .license:
                LicenseSheetView(controller: licenseController)
            }
        }
    }

    /// The sidebar is visible on `.library`/`.record` — hidden entirely on `.editor` so
    /// the editor stays full-bleed with its own «← Библиотека» back affordance.
    private var showSidebar: Bool {
        if case .editor = model.screen { return false }
        return true
    }

    @ViewBuilder
    private func screen(for screen: MainScreen) -> some View {
        switch screen {
        case .library:
            LibraryScreenView(
                directoryProvider: directoryProvider,
                refreshToken: model.libraryRefreshToken,
                onOpen: { url in model.go(to: .editor(url)) },
                onRecordNew: { startRecording() }
            )
        case .record:
            RecordScreenView(viewModel: recorderViewModel, onShowLibrary: { closeRecorder() })
        case .editor(let url):
            EditorScreenView(model: model, projectURL: url, licenseController: licenseController,
                             driveController: driveController, recorderViewModel: recorderViewModel)
        case .settings:
            SettingsScreenView(settings: settings, licenseController: licenseController,
                               onDirectoryChange: onDirectoryChange,
                               onPrivacyChange: onPrivacyChange,
                               onOpenLicenseSheet: { model.sheet = .license })
        case .accounts:
            AccountsScreenView(driveController: driveController)
        case .about:
            AboutScreenView()
        }
    }

    /// Gates the library screen's "Записать первое видео" empty-state button — `MainTopBar`'s
    /// own «Записать» button applies the same `gateAllowed()` re-check independently, since
    /// it owns its own tap handler. Jumps to `.record` unless the trial has expired, in
    /// which case it opens the license sheet instead.
    private func startRecording() {
        if licenseController.gateAllowed() {
            model.go(to: .record)
        } else {
            model.sheet = .license
        }
    }

    /// Closing an append flow returns to the project it came from; closing an ordinary
    /// new-recording flow returns to the library.
    private func closeRecorder() {
        if let target = recorderViewModel.preparedEditorProjectURL {
            recorderViewModel.cancelAppendPreparation()
            model.go(to: .editor(target))
        } else {
            model.go(to: .library)
        }
    }

    /// A hashable identity for the current screen, used to key the `ZStack`'s transition
    /// and the `.animation(value:)` trigger — `MainScreen` itself isn't `Hashable` (its
    /// associated `URL` doesn't need to drive identity beyond "is this an editor screen").
    private func screenIdentity(_ screen: MainScreen) -> String {
        switch screen {
        case .library: return "library"
        case .record: return "record"
        case .editor(let url): return "editor:\(url.path)"
        case .settings: return "settings"
        case .accounts: return "accounts"
        case .about: return "about"
        }
    }
}
