import SwiftUI

/// The main window's record screen: the same `LauncherView` content that used to live in
/// the standalone floating panel (`LauncherWindowController`, now deleted), centered in a
/// fixed 360×430 card (`LauncherWindowLayout.contentSize`) over the main window's screen
/// background instead of its own borderless `NSPanel`.
///
/// `LauncherView` still owns its own `@StateObject SelfPreviewController` +
/// `OnboardingViewModel` and still drives the self-preview camera itself (`onAppear` /
/// `onDisappear` / `onChange` inside `LauncherView`'s body) — none of that changed. What
/// changed is only the host: `MainWindowView`'s screen `ZStack` swaps this view out of the
/// hierarchy entirely when `model.screen` leaves `.record` (see `MainWindowView.screen(for:)`),
/// so `LauncherView`'s `onDisappear` — which already sets
/// `viewModel.cameraPreviewEnabled = false` and stops the self-preview — fires the same way
/// it did when the standalone panel was hidden.
struct RecordScreenView: View {
    @ObservedObject var viewModel: RecorderViewModel
    let onShowLibrary: () -> Void

    var body: some View {
        GeometryReader { proxy in
            LauncherView(viewModel: viewModel, onClose: onShowLibrary, onShowLibrary: onShowLibrary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.Light.line, lineWidth: 1)
                )
                .padding(proxy.size.width < 860 ? Theme.Spacing.sm : Theme.Spacing.lg)
        }
        .background(Theme.Light.background)
    }
}
