import SwiftUI

@main
struct QreataApp: App {
    @StateObject private var recorderViewModel: RecorderViewModel

    init() {
        // Two-phase construction: `sessionFactory` needs to read the view model's current
        // device selection at recording time, but the view model itself needs the factory
        // to be constructed first. `vm` is captured by the closure and assigned right after.
        var vm: RecorderViewModel!
        vm = RecorderViewModel(sessionFactory: { configuration in
            SessionHandleLive(configuration: configuration,
                              cameraID: vm.selectedCameraID,
                              micID: vm.selectedMicID)
        })
        _recorderViewModel = StateObject(wrappedValue: vm)
    }

    var body: some Scene {
        MenuBarExtra("Qreata") {
            MenuBarView(viewModel: recorderViewModel)
        }

        WindowGroup("Редактор", for: URL.self) { $projectURL in
            if let projectURL {
                EditorWindowLoaderView(projectURL: projectURL)
            }
        }
    }
}
