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

    /// Called just before leaving `.editor` — save/stop hooks registered by the editor screen.
    public var editorTeardown: (() -> Void)?
    /// Called just before leaving `.record` — releases the self-preview camera.
    public var recordTeardown: (() -> Void)?

    public init() {}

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
