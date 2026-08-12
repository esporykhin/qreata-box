import AppKit
import AVFoundation
import CoreImage
import SwiftUI

/// The recording-state content of the Loom-style launcher panel: a large timer, a live
/// camera preview (tee-ing the SAME frames the floating bubble shows — see
/// `LauncherCameraFeedController`'s doc comment — rather than opening a second capture
/// session), and Отмена/Пауза-Продолжить/СТОП controls. The floating bubble/HUD
/// (`CameraPreviewWindowController`) keeps existing independently of this panel — closing
/// the popover mid-recording doesn't stop anything, exactly like before this feature.
struct LauncherRecordingView: View {
    @ObservedObject var viewModel: RecorderViewModel
    let cameraFrameMulticast: Multicast<CVPixelBuffer>

    @StateObject private var feed = LauncherCameraFeedController()

    private static let previewWidth: CGFloat = 328
    private static let previewHeight: CGFloat = 184

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                PulsingDot(isPaused: viewModel.isPaused)
                RecordingTimerView(viewModel: viewModel)
                    .font(.system(size: 28, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
            }

            previewArea

            HStack {
                controlColumn(label: "Отмена", diameter: 36, action: performCancel) {
                    Image(systemName: "trash")
                }

                Spacer()

                controlColumn(label: viewModel.isPaused ? "Продолжить" : "Пауза", diameter: 44,
                              action: togglePause) {
                    Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                }

                Spacer()

                controlColumn(label: "СТОП", action: performStop) {
                    ZStack {
                        Circle().fill(Theme.danger)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(.white)
                            .frame(width: 20, height: 20)
                    }
                    .frame(width: 56, height: 56)
                }

                Spacer()

                controlColumn(label: "Перезапуск", diameter: 36, action: performRestart) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
            }
        }
        .padding(16)
        .onAppear { feed.subscribe(to: cameraFrameMulticast) }
        .onDisappear { feed.unsubscribe(from: cameraFrameMulticast) }
    }

    /// One transport control: an icon button (either a plain circular secondary button at
    /// `diameter`, or — for the "СТОП" case, `diameter == nil` — a pre-built label that
    /// already sizes itself) with a small tertiary caption underneath, matching the
    /// Loom-style recording controls row.
    @ViewBuilder
    private func controlColumn(label: String, diameter: CGFloat? = nil, action: @escaping () -> Void,
                                @ViewBuilder icon: () -> some View) -> some View {
        VStack(spacing: 6) {
            if let diameter {
                Button(action: action) { icon() }
                    .buttonStyle(CircularSecondaryButtonStyle(diameter: diameter))
            } else {
                Button(action: action) { icon() }
                    .buttonStyle(.plain)
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .help(label)
    }

    @ViewBuilder
    private var previewArea: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Theme.canvasBackground)
            .frame(width: Self.previewWidth, height: Self.previewHeight)
            .overlay {
                if !viewModel.cameraEnabled {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                } else if let cgImage = feed.cgImage {
                    Image(decorative: cgImage, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    ProgressView()
                }
            }
            .clipped()
    }

    /// Confirms before discarding — same "Удалить запись?" dialog the floating bubble's
    /// hover pill uses (`CameraPreviewWindowController.performCancelWithConfirm`), so the
    /// two paths to "cancel a recording" behave identically regardless of which control
    /// the user reaches for.
    private func performCancel() {
        let alert = NSAlert()
        alert.messageText = "Удалить запись?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Оставить")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await viewModel.cancelRecording() }
    }

    private func performStop() {
        Task {
            if let url = await viewModel.stopRecording() {
                viewModel.openEditorAfterStop?(url)
            }
        }
    }

    /// Confirms before discarding the current take, same as `performCancel` above — a
    /// restart is just as destructive to the take-in-progress (it's cancelled outright,
    /// see `RecorderViewModel.restartRecording()`) and deserves the same guard against an
    /// accidental click.
    private func performRestart() {
        let alert = NSAlert()
        alert.messageText = "Начать запись заново?"
        alert.informativeText = "Текущая запись будет удалена."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Начать заново")
        alert.addButton(withTitle: "Отмена")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await viewModel.restartRecording() }
    }

    private func togglePause() {
        Task {
            if viewModel.isPaused {
                await viewModel.resumeRecording()
            } else {
                await viewModel.pauseRecording()
            }
        }
    }
}

/// Receives live camera frames by subscribing to the SAME `Multicast<CVPixelBuffer>`
/// `CameraPreviewWindowController`'s bubble subscribes to (both ultimately fed by
/// `CameraTrackRecorderLive.previewFrameHandler` via `RecorderViewModel.cameraFrameSink`
/// — see `QreataApp`'s wiring) — no second capture session, no extra camera-indicator
/// light, just a second consumer of the one live stream. Deliberately shows the RAW
/// frame (no virtual-background compositing): the styled/effect view already exists in
/// the floating bubble; duplicating Vision segmentation here for a second, smaller
/// preview would double the CPU cost for no visible benefit.
///
/// `Live`-ish: thin Core Image IO, excluded from the coverage gate (same rationale as
/// `CameraPreviewWindowController`'s own frame consumer).
@MainActor
final class LauncherCameraFeedController: ObservableObject {
    @Published private(set) var cgImage: CGImage?

    private var isProcessing = false
    private let key = UUID()
    private let queue = DispatchQueue(label: "launcher.camera.feed")
    private let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: device) }
        return CIContext()
    }()

    func subscribe(to multicast: Multicast<CVPixelBuffer>) {
        multicast.subscribe(key) { [weak self] pixelBuffer in
            self?.handle(pixelBuffer)
        }
    }

    func unsubscribe(from multicast: Multicast<CVPixelBuffer>) {
        multicast.unsubscribe(key)
    }

    private func handle(_ pixelBuffer: CVPixelBuffer) {
        guard !isProcessing else { return }
        isProcessing = true
        let box = UncheckedSendableBox(pixelBuffer)
        let context = ciContext

        queue.async { [weak self] in
            let image = CIImage(cvPixelBuffer: box.value)
            let cgImage = context.createCGImage(image, from: image.extent)
            Task { @MainActor in
                guard let self else { return }
                self.isProcessing = false
                if let cgImage { self.cgImage = cgImage }
            }
        }
    }
}

/// Renders elapsed time as `mm:ss`, polling `viewModel.currentElapsed()` once a second
/// instead of doing wall-clock math against `phase`'s `started: Date` — the latter would
/// keep counting up through a pause, since it has no idea the session froze its own clock.
struct RecordingTimerView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @State private var elapsed: Double = 0

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Text(formatted)
            .monospacedDigit()
            .onReceive(timer) { _ in elapsed = viewModel.currentElapsed() }
            .onAppear { elapsed = viewModel.currentElapsed() }
    }

    private var formatted: String {
        let total = max(0, Int(elapsed))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Small pulsing red dot next to the recording timer — stops pulsing (holds solid) while
/// paused, so its animation doesn't read as "still actively recording".
struct PulsingDot: View {
    let isPaused: Bool
    @State private var isPulsing = false

    var body: some View {
        Circle()
            .fill(Theme.danger)
            .frame(width: 8, height: 8)
            .opacity(isPaused ? 1 : (isPulsing ? 0.35 : 1))
            .animation(isPaused ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                       value: isPulsing)
            .onAppear { isPulsing = true }
    }
}
