import AppKit
import Combine

/// Owns the menu-bar status item — replaces the old `MenuBarExtra`, which rendered its
/// content as an attached popover. Left-clicking the icon toggles the standalone
/// `LauncherWindowController` window; right-clicking (or Control-click) shows a small
/// context menu with "Выход", since the launcher window itself has no menu bar of its
/// own to hang that on.
///
/// `Live`-ish/AppKit controller: excluded from the coverage gate via the `Views` path
/// segment (see `scripts/check-coverage.sh`), same rationale as
/// `CameraPreviewWindowController`/`LauncherWindowController`.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let windowController: LauncherWindowController
    private let viewModel: RecorderViewModel
    private var phaseObservation: AnyCancellable?

    init(windowController: LauncherWindowController, viewModel: RecorderViewModel) {
        self.windowController = windowController
        self.viewModel = viewModel
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: Self.iconName(for: viewModel.phase),
                                    accessibilityDescription: "Qreata")
            button.target = self
            button.action = #selector(handleClick)
            // Left click toggles the launcher window; right click (handled inside
            // `handleClick`, via `NSApp.currentEvent`) shows the "Выход" context menu.
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        phaseObservation = viewModel.$phase.sink { [weak self] phase in
            self?.statusItem.button?.image = NSImage(systemSymbolName: Self.iconName(for: phase),
                                                       accessibilityDescription: "Qreata")
        }
    }

    @objc private func handleClick() {
        guard let event = NSApp.currentEvent else {
            windowController.toggle()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            windowController.toggle()
        }
    }

    /// Shows the right-click menu directly via `NSMenu.popUp`, rather than the more
    /// common "assign `statusItem.menu`, then `performClick`" trick — that trick
    /// re-dispatches through the button's own `action`, which would re-enter
    /// `handleClick` recursively since this IS that action's handler.
    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "Выход", action: #selector(quit), keyEquivalent: "q")
            .target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private static func iconName(for phase: RecorderPhase) -> String {
        if case .recording = phase {
            return "record.circle.fill"
        }
        return "record.circle"
    }
}
