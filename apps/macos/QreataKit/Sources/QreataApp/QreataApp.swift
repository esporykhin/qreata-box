import SwiftUI

/// Entry point. All actual app construction (status item, single main window, camera
/// bubble) lives in `AppDelegate` — see its doc comment for why this no longer hosts the
/// launcher as a `MenuBarExtra` scene. `Settings` is the smallest scene that satisfies
/// `App`'s `body` requirement without creating any visible window of its own — the app is
/// a regular, Dock-visible app (`LSUIElement = false`); `AppDelegate.applicationDidFinishLaunching`
/// is what actually shows the main window at launch, not this scene.
@main
struct QreataApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
