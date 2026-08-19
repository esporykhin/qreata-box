import AppKit
import Combine

/// Owns the menu-bar status item — replaces the old `MenuBarExtra`, which rendered its
/// content as an attached popover. Left-clicking the icon toggles the standalone
/// `LauncherWindowController` window — EXCEPT while recording, when the launcher window
/// stays hidden (see `LauncherWindowController`'s auto-hide behavior) and a click instead
/// re-surfaces whichever recording UI is up (`CameraPreviewWindowController.bringToFront`,
/// the floating bubble or the camera-off HUD pill), so recording controls are never more
/// than a click away even if some other window is covering them. Right-clicking (or
/// Control-click) shows a small context menu — "Мои записи", "Настройки…", "О программе
/// Qreata", then "Выход" — since the launcher window itself has no menu bar of its own to
/// hang any of that on.
///
/// `Live`-ish/AppKit controller: excluded from the coverage gate via the `Views` path
/// segment (see `scripts/check-coverage.sh`), same rationale as
/// `CameraPreviewWindowController`/`LauncherWindowController`.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let windowController: LauncherWindowController
    private let cameraPreviewController: CameraPreviewWindowController
    private let viewModel: RecorderViewModel
    private let onShowMainWindow: () -> Void
    private let onShowLibrary: () -> Void
    private let onShowSettings: () -> Void
    private let onShowAbout: () -> Void
    private var phaseObservation: AnyCancellable?

    init(windowController: LauncherWindowController, cameraPreviewController: CameraPreviewWindowController,
         viewModel: RecorderViewModel, onShowMainWindow: @escaping () -> Void = {},
         onShowLibrary: @escaping () -> Void = {},
         onShowSettings: @escaping () -> Void = {}, onShowAbout: @escaping () -> Void = {}) {
        self.windowController = windowController
        self.cameraPreviewController = cameraPreviewController
        self.viewModel = viewModel
        self.onShowMainWindow = onShowMainWindow
        self.onShowLibrary = onShowLibrary
        self.onShowSettings = onShowSettings
        self.onShowAbout = onShowAbout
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
            toggleOrFocusRecording()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            toggleOrFocusRecording()
        }
    }

    /// While recording, the launcher window is deliberately hidden (see
    /// `LauncherWindowController`) — clicking the icon must never reopen it mid-recording,
    /// so this brings the bubble/HUD forward instead. Every other phase (idle, preparing,
    /// error) shows/focuses the single main window.
    private func toggleOrFocusRecording() {
        if case .recording = viewModel.phase {
            cameraPreviewController.bringToFront()
        } else {
            onShowMainWindow()
        }
    }

    /// Shows the right-click menu directly via `NSMenu.popUp`, rather than the more
    /// common "assign `statusItem.menu`, then `performClick`" trick — that trick
    /// re-dispatches through the button's own `action`, which would re-enter
    /// `handleClick` recursively since this IS that action's handler.
    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "Мои записи", action: #selector(showLibrary), keyEquivalent: "")
            .target = self
        menu.addItem(withTitle: "Настройки…", action: #selector(showSettings), keyEquivalent: ",")
            .target = self
        menu.addItem(withTitle: "О программе Qreata", action: #selector(showAbout), keyEquivalent: "")
            .target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Выход", action: #selector(quit), keyEquivalent: "q")
            .target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    @objc private func showLibrary() {
        onShowLibrary()
    }

    @objc private func showSettings() {
        onShowSettings()
    }

    @objc private func showAbout() {
        onShowAbout()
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
