import Foundation
import EditModel
import Recorder

/// The single main window's current screen.
public enum MainScreen: Equatable {
    case library
    case record
    case editor(URL)
    /// «Настройки» sidebar destination — «Общие»/«Лицензия» sections in the main content
    /// area (see `SettingsScreenView`), replacing the old `SettingsSheetView` modal.
    case settings
    /// «Аккаунты» sidebar destination — the Google Drive connection card (see
    /// `AccountsScreenView`).
    case accounts
    /// «О программе» sidebar destination (see `AboutScreenView`), replacing the old
    /// `AboutSheetView` modal that had no way to close itself.
    case about
}

/// A sheet presented over the single main window. Settings/Accounts/About moved from
/// modal sheets to real screens (see `MainScreen`) — License stays a sheet since key entry
/// is a focused, one-off task that's right for a modal. `AppDelegate`'s status-menu
/// closures set `MainWindowModel.sheet` directly (after showing the main window) since
/// they have no other way to reach into the SwiftUI hierarchy.
public enum MainSheet: Identifiable, Equatable {
    case license

    public var id: Self { self }
}

/// Pure navigation policy for the single main window.
@MainActor
public final class MainWindowModel: ObservableObject {
    @Published public private(set) var screen: MainScreen = .library
    /// Bumped whenever the recordings directory changes (Settings' `onDirectoryChange`) so
    /// `LibraryScreenView` reloads its entries in place. The library screen is never
    /// re-shown to pick up the change — it's already part of the single main window, so
    /// there's no separate window to re-show or steal focus with.
    @Published public private(set) var libraryRefreshToken: Int = 0
    /// The sheet currently presented over the main window, if any — `nil` means none.
    @Published public var sheet: MainSheet?

    /// Called just before leaving `.editor` — save/stop hooks registered by the editor screen.
    public var editorTeardown: (() -> Void)?
    /// Called just before leaving `.record` — releases the self-preview camera.
    public var recordTeardown: (() -> Void)?

    /// Editor-mode top-bar context, published by `EditorWindowView` once its project has
    /// finished loading so `MainTopBar` — a sibling of the editor screen in the view
    /// tree, not an ancestor — can render undo/redo/«Экспорт» without owning either view
    /// model itself. `nil` outside `.editor` or before the load completes.
    ///
    /// `editorViewModel`/`editorExportViewModel` are reassigned to the SAME object
    /// reference on every relevant state change (see `EditorWindowView`'s `onChange`
    /// hooks) purely to ride `@Published`'s "publish on every set" semantics — that
    /// reassignment is what tells `MainTopBar` (via its own `@ObservedObject var model`)
    /// to re-render and re-read `canUndo`/`canRedo`/`phase`, without `MainTopBar` needing
    /// its own direct subscription to either view model.
    @Published public var editorViewModel: EditorViewModel?
    @Published public var editorExportViewModel: ExportViewModel?
    /// Re-checked at "Экспорт" tap time rather than trusting a cached bool, so a trial
    /// that expires mid-session blocks the export immediately. Set alongside
    /// `editorViewModel`/`editorExportViewModel`.
    public var editorCheckExportAllowed: () -> Bool = { true }
    /// Called instead of starting the export when `editorCheckExportAllowed()` fails —
    /// shows the blocked message in `EditorWindowView`'s export sheet.
    public var editorOnExportBlocked: () -> Void = {}
    /// Starts the normal recorder flow with the current project as an append target.
    /// Published editor context owns the concrete closure; the top bar only invokes it.
    public var editorOnAddClip: () -> Void = {}
    /// Starts Replace Take for a validated source-time interval selected by the editor.
    public var editorOnReplaceVideo: (TimeRange) -> Void = { _ in }
    public var editorOnReplaceTake: (TimeRange) -> Void = { _ in }

    /// DEBUG ONLY — set by `AppDelegate`'s `--panels-open` launch argument so
    /// `EditorScreenView` opens the next `.editor` navigation with a contextual panel
    /// already selected (normally the panel starts closed until the user taps a rail
    /// icon). Exists purely so real-window screenshot verification can capture both side
    /// panels open without driving an actual click. Harmless/unused outside that debug
    /// path — see `AppDelegate.applicationDidFinishLaunching`.
    public var debugForcedInitialTool: EditorTool?

    public init() {}

    /// Navigates to the «Настройки» screen — the status item / App menu entry points.
    public func openSettings() {
        go(to: .settings)
    }

    /// Navigates to the «Аккаунты» screen directly — used by the export sheet's
    /// «Открыть настройки» button when Google Drive isn't connected yet.
    public func openSettingsAccountsTab() {
        go(to: .accounts)
    }

    /// Signals `LibraryScreenView` to reload its entries, regardless of which screen is
    /// currently visible.
    public func bumpLibraryRefresh() {
        libraryRefreshToken += 1
    }

    /// Atomically preserves the editor project as the recorder's append target before
    /// navigation tears the editor view down. Keeping this handoff out of a short-lived
    /// SwiftUI closure makes the editor → recorder contract directly testable.
    public func startAddingClip(to projectURL: URL, recorder: RecorderViewModel) {
        recorder.prepareToAppendClip(to: projectURL)
        guard recorder.appendTargetProjectURL == projectURL else { return }
        go(to: .record)
    }

    public func startReplacingTake(in projectURL: URL, sourceRange: TimeRange,
                                   recorder: RecorderViewModel, videoOnly: Bool = false) {
        guard sourceRange.start.isFinite, sourceRange.end.isFinite,
              sourceRange.start >= 0,
              sourceRange.end > sourceRange.start,
              sourceRange.end - sourceRange.start >= Timeline.minSegmentLength else { return }
        recorder.prepareToReplaceTake(in: projectURL, sourceRange: sourceRange, videoOnly: videoOnly)
        guard recorder.replaceTakePreparation
            == RecorderViewModel.ReplaceTakePreparation(projectURL: projectURL, sourceRange: sourceRange, videoOnly: videoOnly) else { return }
        go(to: .record)
    }

    /// Navigates to `screen`, running the relevant teardown hook when leaving `.editor` or
    /// `.record` for a different screen. Navigating to the current screen is a no-op and
    /// never runs teardown. `.settings`/`.accounts`/`.about` carry no teardown of their
    /// own — navigating between them (or to/from `.library`) is always a plain no-op here.
    public func go(to screen: MainScreen) {
        guard screen != self.screen else { return }
        switch self.screen {
        case .editor:
            editorTeardown?()
        case .record:
            recordTeardown?()
        case .library, .settings, .accounts, .about:
            break
        }
        self.screen = screen
    }
}
