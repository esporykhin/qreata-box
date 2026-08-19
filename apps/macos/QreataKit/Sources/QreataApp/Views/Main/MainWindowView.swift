import SwiftUI

/// Root view of the single main window: `MainTopBar` over a screen container that
/// cross-fades/scales between the library, record, and editor screens as `model.screen`
/// changes. Task 1 wires up the navigation shell only — the three screens are placeholder
/// `Text`s here; real content lands in Tasks 2–4.
struct MainWindowView: View {
    @ObservedObject var model: MainWindowModel

    var body: some View {
        VStack(spacing: 0) {
            MainTopBar(model: model)
            Theme.separator
            ZStack {
                screen(for: model.screen)
                    .id(screenIdentity(model.screen))
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.22), value: screenIdentity(model.screen))
        }
        .background(Theme.editorBackground)
        .frame(minWidth: 1000, minHeight: 640)
    }

    @ViewBuilder
    private func screen(for screen: MainScreen) -> some View {
        switch screen {
        case .library:
            Text("Библиотека")
                .foregroundStyle(.white)
        case .record:
            Text("Запись")
                .foregroundStyle(.white)
        case .editor(let url):
            Text("Редактор — \(url.deletingPathExtension().lastPathComponent)")
                .foregroundStyle(.white)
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
        }
    }
}
