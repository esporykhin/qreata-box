import AppKit
import AVFoundation
import CoreImage
import EditModel
import Recorder
import RenderEngine
import SwiftUI

/// Floating circular camera bubble shown while recording with the camera enabled — mirrors
/// the classic screen-recorder "talking head" overlay. Lives outside the menu-bar popover
/// (an `NSPanel`, not SwiftUI) so it can float above every other window and space.
///
/// IMPORTANT: this panel belongs to our own app bundle, so `ScreenTrackRecorderLive`'s
/// whole-application exclusion (`SCContentFilter(display:excludingApplications:exceptingWindows:)`,
/// see `resolveOwnApplication()` there) keeps it out of the recorded video automatically —
/// no bubble-specific capture logic is needed here. This also covers the case where the
/// panel is created *after* recording already started (it always is — the bubble only
/// appears once recording begins), which a per-window exclusion snapshot taken once at
/// stream setup could not.
///
/// Also owns a second, sibling panel (`presentHUD`) for the "camera OFF" case: same
/// pause/stop/cancel controls, floating standalone with no video, shown/hidden through
/// `RecorderViewModel.recordingHUDPresenter` independently of the camera bubble above.
///
/// `Live`-ish: excluded from the coverage gate as a thin AppKit/AVFoundation IO wrapper
/// with no fake seam to unit test against (same rationale as the `*Live` recorder types).
@MainActor
final class CameraPreviewWindowController {
    private static let diameter: CGFloat = 180
    private static let margin: CGFloat = 24
    private static let hudSize = NSSize(width: 220, height: 60)

    /// Weak: this controller is retained by `QreataApp` for the app's lifetime; the view
    /// model isn't retained back the other way to avoid a cycle. Wired once in
    /// `QreataApp.init`, right after both exist.
    weak var viewModel: RecorderViewModel?

    private var panel: NSPanel?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var pillHostingView: NSHostingView<RecordingPillView>?
    private var isBubbleVisible = false
    /// The session the bubble is currently showing — kept around (not just consumed once
    /// in `show(session:)`) so `setEffect(_:)` can rebuild the content layer later, when
    /// the background-switcher pill control cycles the effect mid-recording, without the
    /// caller having to hand the session back in again.
    private var currentSession: AVCaptureSession?

    private var hudPanel: NSPanel?

    // MARK: - Virtual-background compositor (Task 8)
    //
    // When `effect` is non-nil, frames come from `updateFrame(_:)` (fed by
    // `CameraTrackRecorderLive.previewFrameHandler` via `SessionHandleLive`/
    // `RecorderViewModel.cameraFrameSink`) instead of `AVCaptureVideoPreviewLayer` —
    // composited through the SAME `CameraEffectCompositor` math `RenderLoopLive` uses for
    // export, so the live bubble and the exported video never visibly disagree. When
    // `effect` is nil, `previewLayer` (the original path) is used untouched.

    /// The effect chosen for this bubble session — read once, at `show(session:)` time,
    /// from `viewModel.cameraBackground`; not re-read while showing (the setup screen
    /// where it's chosen is gone by the time recording is live).
    private var effect: CameraBackgroundEffect?
    /// Hosts the composited `CGImage` when `effect != nil`; replaces `previewLayer` in
    /// that case (see `show(session:)`).
    private var effectLayer: CALayer?
    /// Simple backpressure: `updateFrame` drops a frame outright rather than queuing if
    /// the previous one is still being composited — a live 30fps camera feed producing
    /// frames faster than Vision segmentation can keep up must never build an unbounded
    /// backlog.
    private var isProcessingFrame = false
    /// Vision segmentation is throttled to every other frame (real-time person
    /// segmentation on every single frame is unnecessary for a small bubble and wastes
    /// CPU); the frames in between reuse this cached mask.
    private var lastMask: CIImage?
    private var frameIndex = 0
    private let frameProcessingQueue = DispatchQueue(label: "camera.preview.compositor")
    private let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: device) }
        return CIContext()
    }()
    private let segmentation = PersonSegmentationLive()
    /// Diagnosability (user smoke feedback: "background doesn't apply" reports were hard
    /// to root-cause from the log alone) — reset whenever `effect` changes, set once the
    /// first composited frame for the CURRENT effect actually lands in `effectLayer`, so
    /// `~/Library/Logs/Qreata/qreata.log` shows whether compositing is even running, not
    /// just whether the effect was selected.
    private var hasLoggedFirstEffectFrame = false

    /// Shows the bubble wired to `session`, or hides it when `session` is `nil`. Safe to
    /// call repeatedly (e.g. on every phase change) — it no-ops when already in the
    /// requested state.
    func present(session: AVCaptureSession?) {
        guard let session else {
            hide()
            return
        }
        show(session: session)
    }

    /// Brings whichever surface is currently representing the live recording — the camera
    /// bubble, or (camera off) the standalone HUD pill — frontmost without stealing key
    /// focus. Used by `StatusItemController`: while recording, clicking the menu-bar icon
    /// must never reopen the launcher's settings panel (see `LauncherWindowController`'s
    /// auto-hide-on-recording behavior) — the bubble/HUD is already the whole UI at that
    /// point, so a click just re-surfaces it if some other window is currently covering it.
    /// A no-op when neither is showing (shouldn't happen while actually recording, but
    /// guards against the race between `phase` flipping and the presenter callbacks firing).
    func bringToFront() {
        if isBubbleVisible {
            panel?.orderFrontRegardless()
        } else {
            hudPanel?.orderFrontRegardless()
        }
    }

    /// Standalone floating controls pill for the "camera OFF" case — no video to bubble,
    /// so the pause/stop/cancel controls float on their own instead of appearing on hover
    /// over a bubble. Skips showing when the camera bubble is already up (it carries the
    /// same controls via its own hover pill) so the two never stack.
    func presentHUD(_ show: Bool) {
        guard show else {
            hudPanel?.orderOut(nil)
            return
        }
        guard !isBubbleVisible, let viewModel else { return }
        let panel = hudPanel ?? makeHUDPanel(with: viewModel)
        hudPanel = panel
        positionBottomRight(panel, size: Self.hudSize)
        panel.orderFrontRegardless()
    }

    private func show(session: AVCaptureSession) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        isBubbleVisible = true
        currentSession = session
        effect = viewModel?.cameraBackground
        resetEffectState()
        FileLog.log("CameraPreviewWindowController.show: effect=\(Self.describe(effect))")

        rebuildContentLayer()

        positionBottomRight(panel, size: NSSize(width: Self.diameter, height: Self.diameter))
        panel.orderFrontRegardless()
    }

    /// Cycles the camera bubble's virtual-background effect (Нет → Размытие → Цвет →
    /// Нет, fixed defaults: blur 0.7, color `#141418`) — called from the hover pill's
    /// background-switcher button. Updates the live compositor immediately (rebuilds the
    /// content layer if the nil/non-nil-ness of the effect changed) AND
    /// `RecorderViewModel.cameraBackground` (so the recorded project's initial
    /// `cameraLayer.background` carries the final choice — see `RecorderViewModel
    /// .setCameraBackground(_:)`'s doc comment).
    private func performCycleBackground() {
        let next = Self.nextBackground(after: effect)
        FileLog.log("CameraPreviewWindowController.performCycleBackground: \(Self.describe(effect)) -> \(Self.describe(next))")
        setEffect(next)
        viewModel?.setCameraBackground(next)
    }

    private static func nextBackground(after effect: CameraBackgroundEffect?) -> CameraBackgroundEffect? {
        switch effect {
        case .none: return .blur(intensity: 0.7)
        case .blur: return .color(hex: "#141418")
        case .color: return nil
        }
    }

    /// Applies a new effect to the already-showing bubble: rebuilds the content layer
    /// (switching between the plain `AVCaptureVideoPreviewLayer` path and the composited
    /// `CALayer` path, or just resetting mask/frame state if both old and new are
    /// non-nil-but-different) and resets throttling state so the next frame recomputes a
    /// fresh mask rather than reusing one from the old effect. A no-op when the bubble
    /// isn't currently shown, or the effect isn't actually changing.
    private func setEffect(_ newEffect: CameraBackgroundEffect?) {
        guard isBubbleVisible, effect != newEffect else { return }
        effect = newEffect
        resetEffectState()
        rebuildContentLayer()
    }

    private func resetEffectState() {
        lastMask = nil
        frameIndex = 0
        isProcessingFrame = false
        hasLoggedFirstEffectFrame = false
    }

    /// Builds whichever content layer the current `effect` needs and swaps it in — shared
    /// by `show(session:)` (first display) and `setEffect(_:)` (mid-recording switch).
    private func rebuildContentLayer() {
        guard let panel, let currentSession else { return }
        panel.contentView?.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        previewLayer = nil
        effectLayer = nil

        if effect != nil {
            // Effect active: driven by `updateFrame(_:)` off `videoDataOutput`'s frames
            // instead — see this type's "Virtual-background compositor" doc comment.
            let layer = CALayer()
            layer.frame = CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter)
            layer.contentsGravity = .resizeAspectFill
            panel.contentView?.layer?.addSublayer(layer)
            effectLayer = layer
        } else {
            let layer = AVCaptureVideoPreviewLayer(session: currentSession)
            layer.videoGravity = .resizeAspectFill
            layer.frame = CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter)
            panel.contentView?.layer?.addSublayer(layer)
            previewLayer = layer
        }
    }

    private nonisolated static func describe(_ effect: CameraBackgroundEffect?) -> String {
        switch effect {
        case .none: "nil"
        case .blur(let intensity): "blur(\(intensity))"
        case .color(let hex): "color(\(hex))"
        }
    }

    /// Receives one live BGRA frame from the camera (`RecorderViewModel.cameraFrameSink`,
    /// ultimately `CameraTrackRecorderLive.previewFrameHandler`) and, when a virtual-
    /// background effect is active, composites and displays it. A no-op whenever there's
    /// no effect (the `AVCaptureVideoPreviewLayer` path handles that case on its own,
    /// directly off the capture session) or the bubble isn't currently shown.
    ///
    /// Compositing runs on `frameProcessingQueue`, not here — Vision segmentation is not
    /// free, and this is called from `updateFrame`'s caller at up to the camera's full
    /// frame rate. Any failure along the way (Vision finds no person, `CIContext` fails to
    /// render) degrades to showing the raw frame rather than dropping it, matching
    /// `RenderLoopLive`'s own error-resilience policy for this effect.
    func updateFrame(_ pixelBuffer: CVPixelBuffer) {
        guard isBubbleVisible, let effect, let layer = effectLayer, !isProcessingFrame else { return }
        isProcessingFrame = true
        frameIndex += 1
        let recomputeMask = lastMask == nil || frameIndex.isMultiple(of: 2)
        // None of `CVPixelBuffer`, `CameraBackgroundEffect`, `PersonSegmentationLive`, or
        // `CALayer` are `Sendable` — bundled into one `@unchecked Sendable` box (this
        // method's own guards establish nothing else touches them concurrently) so the
        // background closure below can capture them without a pile of individual opt-outs.
        let input = UncheckedSendableBox((pixelBuffer: pixelBuffer, effect: effect,
                                          cachedMask: lastMask, seg: segmentation, layer: layer))
        let context = ciContext

        frameProcessingQueue.async { [weak self] in
            let (pixelBuffer, effect, cachedMask, seg, layer) = input.value
            var mask = cachedMask
            if recomputeMask {
                mask = seg.mask(for: pixelBuffer)
                if mask == nil {
                    // Diagnosability: this is exactly the state a "фон не применяется"
                    // report looks like from the user's side — Vision found no person (bad
                    // lighting/framing) or the request itself failed. Logged every time a
                    // recompute comes back empty, not just once, since an intermittent
                    // failure (flickering effect) is itself useful signal.
                    FileLog.log("CameraPreviewWindowController.updateFrame: segmentation returned no mask (effect=\(Self.describe(effect)))")
                }
            }
            let source = CIImage(cvPixelBuffer: pixelBuffer)
            let composed = CameraEffectCompositor.apply(effect, to: source, mask: mask)
            let cgImage = context.createCGImage(composed, from: composed.extent)

            Task { @MainActor in
                guard let self else { return }
                self.isProcessingFrame = false
                if let mask { self.lastMask = mask }
                if let cgImage {
                    layer.contents = cgImage
                    if !self.hasLoggedFirstEffectFrame {
                        self.hasLoggedFirstEffectFrame = true
                        FileLog.log("CameraPreviewWindowController.updateFrame: first composited frame displayed (effect=\(Self.describe(effect)))")
                    }
                }
            }
        }
    }

    /// Just hides the panel — deliberately does NOT touch `previewLayer.session`.
    ///
    /// An earlier version eagerly cleared it here (`previewLayer.session = nil`, then
    /// removed the layer from its superlayer) to neutralize a stop-hang hypothesis: the
    /// preview layer sharing `CameraTrackRecorderLive`'s `AVCaptureSession` might keep
    /// that session's graph busy and make `AVCaptureMovieFileOutput.stopRecording()`'s
    /// delegate callback behave differently. That hypothesis is now proven not just
    /// unnecessary but actively harmful: detaching the layer from a session that's still
    /// recording is itself a capture-graph reconfiguration event, and a live repro caught
    /// it triggering exactly the kind of early `AVCaptureMovieFileOutput` finalize this
    /// whole recorder has been chasing (in that repro the finalize happened to be benign —
    /// a complete file — but the underlying mechanism is exactly the "reconfiguring an
    /// active session's graph can finalize the movie output" class of bug that motivated
    /// `CameraTrackRecorderLive.attachPreviewIfNeeded`'s reordering in the first place, so
    /// there is no reason to court it here too). The layer is simply replaced wholesale
    /// the next time `show(session:)` runs (which already clears old sublayers first) —
    /// or, if the camera track itself is being torn down, dies along with the session/app
    /// state naturally. No explicit detach needed.
    private func hide() {
        isBubbleVisible = false
        panel?.orderOut(nil)
        setPillVisible(false, animated: false)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered,
                             defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.ignoresMouseEvents = false

        let content = HoverTrackingView(frame: NSRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter))
        content.wantsLayer = true
        content.layer?.cornerRadius = Self.diameter / 2
        content.layer?.masksToBounds = true
        content.onHoverChange = { [weak self] hovering in
            self?.setPillVisible(hovering, animated: true)
        }
        panel.contentView = content

        return panel
    }

    /// Shows/hides the hover-triggered controls pill overlaid on the camera bubble,
    /// building it lazily (it needs `viewModel`, which may not be set yet the very first
    /// time `show(session:)` runs during app startup wiring).
    private func setPillVisible(_ visible: Bool, animated: Bool) {
        guard let panel, let content = panel.contentView else { return }

        if visible, pillHostingView == nil, let viewModel {
            let pill = RecordingPillView(
                viewModel: viewModel,
                onStop: { [weak self] in self?.performStop() },
                onCancel: { [weak self] in self?.performCancelWithConfirm() },
                onRestart: { [weak self] in self?.performRestartWithConfirm() },
                // `nil` on the camera-OFF standalone HUD pill (`makeHUDPanel`) — there's
                // no camera video for a background effect to apply to there.
                onCycleBackground: { [weak self] in self?.performCycleBackground() })
            let hosting = NSHostingView(rootView: pill)
            hosting.frame = pillFrame(in: content.bounds)
            hosting.autoresizingMask = [.width, .minXMargin, .maxXMargin]
            hosting.alphaValue = 0
            content.addSubview(hosting)
            pillHostingView = hosting
        }

        guard let hosting = pillHostingView else { return }
        let apply = { hosting.alphaValue = visible ? 1 : 0 }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                hosting.animator().alphaValue = visible ? 1 : 0
            }
        } else {
            apply()
        }
    }

    private func pillFrame(in bounds: CGRect) -> CGRect {
        let width = bounds.width - 16
        let height: CGFloat = 32
        return CGRect(x: 8, y: 8, width: width, height: height)
    }

    private func makeHUDPanel(with viewModel: RecorderViewModel) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.hudSize),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered,
                             defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.ignoresMouseEvents = false

        let pill = RecordingPillView(
            viewModel: viewModel,
            onStop: { [weak self] in self?.performStop() },
            onCancel: { [weak self] in self?.performCancelWithConfirm() },
            onRestart: { [weak self] in self?.performRestartWithConfirm() })
        let hosting = NSHostingView(rootView: pill)
        hosting.frame = NSRect(origin: .zero, size: Self.hudSize)
        panel.contentView = hosting

        return panel
    }

    /// Same "stop, then open the finished project" flow as the menu bar's "Стоп" button —
    /// routed through `viewModel.openEditorAfterStop` (wired by `LauncherView`, which owns
    /// the `openWindow` environment action this controller has no access to).
    private func performStop() {
        guard let viewModel else { return }
        Task { @MainActor in
            if let url = await viewModel.stopRecording() {
                viewModel.openEditorAfterStop?(url)
            }
        }
    }

    private func performCancelWithConfirm() {
        let alert = NSAlert()
        alert.messageText = "Удалить запись?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Оставить")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let viewModel else { return }
        Task { @MainActor in
            await viewModel.cancelRecording()
        }
    }

    /// Same confirm dialog `LauncherRecordingView.performRestart` used to show before the
    /// launcher panel stopped rendering recording-state UI (see `LauncherWindowController`'s
    /// auto-hide-on-recording behavior) — restarting mid-take is just as destructive as
    /// cancelling, so it gets the same guard against an accidental click.
    private func performRestartWithConfirm() {
        let alert = NSAlert()
        alert.messageText = "Начать запись заново?"
        alert.informativeText = "Текущая запись будет удалена."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Начать заново")
        alert.addButton(withTitle: "Отмена")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let viewModel else { return }
        Task { @MainActor in
            await viewModel.restartRecording()
        }
    }

    /// Default placement: bottom-right of the main screen, inset by `margin`. The user can
    /// drag it anywhere afterward via `isMovableByWindowBackground`.
    private func positionBottomRight(_ panel: NSPanel, size: NSSize) {
        guard let screenFrame = NSScreen.main?.visibleFrame else { return }
        let origin = NSPoint(x: screenFrame.maxX - size.width - Self.margin,
                              y: screenFrame.minY + Self.margin)
        panel.setFrameOrigin(origin)
    }
}

/// Content view for the camera bubble panel — hosts the video preview layer and reports
/// mouse hover in/out so the controller can fade the controls pill overlay in and out.
private final class HoverTrackingView: NSView {
    var onHoverChange: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(rect: bounds,
                                   options: [.mouseEnteredAndExited, .activeAlways],
                                   owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange?(false)
    }
}

/// Compact dark capsule with the recording timer + pause/stop/cancel controls, shared by
/// the camera bubble's hover overlay and the camera-off standalone HUD pill.
private struct RecordingPillView: View {
    @ObservedObject var viewModel: RecorderViewModel
    let onStop: () -> Void
    let onCancel: () -> Void
    /// Discards the current take and starts a fresh one — the same capability
    /// `LauncherRecordingView`'s "Перезапуск" control used to provide before the launcher
    /// panel stopped rendering recording-state UI at all (see `LauncherWindowController`'s
    /// auto-hide-on-recording behavior).
    let onRestart: () -> Void
    /// Cycles the camera bubble's virtual-background effect. `nil` hides the control
    /// entirely — the camera-OFF standalone HUD pill (`CameraPreviewWindowController
    /// .makeHUDPanel`) has no camera video for an effect to apply to.
    var onCycleBackground: (() -> Void)?

    @State private var elapsed: Double = 0
    /// Briefly shows the new mode's label next to the background-switcher icon after it's
    /// tapped, then fades it back out — the icon alone doesn't say WHICH of the three
    /// modes is now active.
    @State private var backgroundFlashVisible = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 8) {
            Text(formattedElapsed)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()

            if let onCycleBackground {
                if backgroundFlashVisible {
                    Text(backgroundLabelText)
                        .font(.system(size: 10, weight: .medium))
                        .transition(.opacity)
                }

                Button(action: { cycleBackground(onCycleBackground) }) {
                    Image(systemName: "person.and.background.dotted")
                }
                .buttonStyle(.plain)
                .help("Фон камеры: \(backgroundLabelText)")
            }

            Button(action: togglePause) {
                Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.plain)
            .help(viewModel.isPaused ? "Продолжить" : "Пауза")

            Button(action: onStop) {
                Image(systemName: "stop.fill")
            }
            .buttonStyle(.plain)
            .help("Стоп")

            Button(action: onCancel) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .help("Отменить")

            Button(action: onRestart) {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.plain)
            .help("Перезапустить")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.black.opacity(0.78)))
        .onReceive(timer) { _ in elapsed = viewModel.currentElapsed() }
        .onAppear { elapsed = viewModel.currentElapsed() }
    }

    private var formattedElapsed: String {
        let total = max(0, Int(elapsed))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private var backgroundLabelText: String {
        switch viewModel.cameraBackground {
        case .none: "Нет"
        case .blur: "Размытие"
        case .color: "Цвет"
        }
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

    private func cycleBackground(_ action: () -> Void) {
        action()
        withAnimation { backgroundFlashVisible = true }
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            withAnimation { backgroundFlashVisible = false }
        }
    }
}

/// Opts a bundle of non-`Sendable` values into crossing a `@Sendable` closure boundary
/// explicitly, for the narrow case (a background-queue compositing hop) where the
/// caller's own guards already establish nothing else touches them concurrently. Mirrors
/// `Recorder`'s own `UncheckedSendableBox` (internal to that module, so not reusable here).
/// Internal (not `private`) — also used by `PreviewPlayerView.EditorCameraBubbleCompositor`,
/// the editor's real-effect-rendering counterpart to this file's live bubble compositor.
struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
