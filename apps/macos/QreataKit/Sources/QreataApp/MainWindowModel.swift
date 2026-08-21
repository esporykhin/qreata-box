import Foundation

/// The single main window's current screen.
public enum MainScreen: Equatable {
    case library
    case record
    case editor(URL)
}

/// A sheet presented over the single main window — Settings/About/License replace the
/// separate `SettingsWindowController`/`AboutWindowController` windows this wave deletes.
/// `AppDelegate`'s status-menu closures set `MainWindowModel.sheet` directly (after showing
/// the main window) since they have no other way to reach into the SwiftUI hierarchy.
public enum MainSheet: Identifiable, Equatable {
    case settings
    case about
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
    /// The tab `SettingsSheetView` opens on, read once when `.settings` is presented.
    /// Lets the export sheet's «Открыть настройки» button land directly on «Аккаунты»
    /// instead of always reopening on «Общие». Internal (not `public`, unlike `sheet`)
    /// since `SettingsTab` itself is internal — both are only ever touched from within
    /// this module.
    @Published var settingsInitialTab: SettingsTab = .general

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

    /// DEBUG ONLY — set by `AppDelegate`'s `--panels-open` launch argument so
    /// `EditorScreenView` opens the next `.editor` navigation with a contextual panel
    /// already selected (normally the panel starts closed until the user taps a rail
    /// icon). Exists purely so real-window screenshot verification can capture both side
    /// panels open without driving an actual click. Harmless/unused outside that debug
    /// path — see `AppDelegate.applicationDidFinishLaunching`.
    public var debugForcedInitialTool: EditorTool?

    public init() {}

    /// Opens the settings sheet on its default «Общие» tab — the status item / App menu
    /// entry points. Resets `settingsInitialTab` so a previous «Аккаунты» deep-link
    /// (`openSettingsAccountsTab`) doesn't linger into an unrelated settings visit.
    public func openSettings() {
        settingsInitialTab = .general
        sheet = .settings
    }

    /// Opens the settings sheet directly on the «Аккаунты» tab — used by the export
    /// sheet's «Открыть настройки» button when Google Drive isn't connected yet.
    public func openSettingsAccountsTab() {
        settingsInitialTab = .accounts
        sheet = .settings
    }

    /// Signals `LibraryScreenView` to reload its entries, regardless of which screen is
    /// currently visible.
    public func bumpLibraryRefresh() {
        libraryRefreshToken += 1
    }

    /// Navigates to `screen`, running the relevant teardown hook when leaving `.editor` or
    /// `.record` for a different screen. Navigating to the current screen is a no-op and
    /// never runs teardown.
    public func go(to screen: MainScreen) {
        guard screen != self.screen else { return }
        switch self.screen {
        case .editor:
            editorTeardown?()
        case .record:
            recordTeardown?()
        case .library:
            break
        }
        self.screen = screen
    }
}
