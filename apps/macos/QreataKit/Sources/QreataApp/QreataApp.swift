import SwiftUI

@main
struct QreataApp: App {
    var body: some Scene {
        MenuBarExtra("Qreata") {
            Button("Выход") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
