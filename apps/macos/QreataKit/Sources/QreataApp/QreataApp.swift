import SwiftUI

/// Entry point. All actual app construction (status item, standalone launcher window,
/// camera bubble, editor windows) lives in `AppDelegate` — see its doc comment for why
/// this no longer hosts the launcher as a `MenuBarExtra` scene. `Settings` is the
/// smallest scene that satisfies `App`'s `body` requirement without creating any visible
/// window at launch (this is an `LSUIElement` app — nothing should appear on its own).
@main
struct QreataApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
