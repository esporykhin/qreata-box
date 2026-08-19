import Foundation

/// The single main window's current screen.
public enum MainScreen: Equatable {
    case library
    case record
    case editor(URL)
}

/// Pure navigation policy for the single main window.
@MainActor
public final class MainWindowModel: ObservableObject {
    @Published public private(set) var screen: MainScreen = .library

    /// Called just before leaving `.editor` — save/stop hooks registered by the editor screen.
    public var editorTeardown: (() -> Void)?
    /// Called just before leaving `.record` — releases the self-preview camera.
    public var recordTeardown: (() -> Void)?

    public init() {}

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
