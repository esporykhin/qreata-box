import AppKit
import AVFoundation
import CoreImage
import EditModel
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
        effect = viewModel?.cameraBackground
        lastMask = nil
        frameIndex = 0
        isProcessingFrame = false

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
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter)
            panel.contentView?.layer?.addSublayer(layer)
            previewLayer = layer
        }

        positionBottomRight(panel, size: NSSize(width: Self.diameter, height: Self.diameter))
        panel.orderFrontRegardless()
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
            let mask = recomputeMask ? seg.mask(for: pixelBuffer) : cachedMask
            let source = CIImage(cvPixelBuffer: pixelBuffer)
            let composed = CameraEffectCompositor.apply(effect, to: source, mask: mask)
            let cgImage = context.createCGImage(composed, from: composed.extent)

            Task { @MainActor in
                guard let self else { return }
                self.isProcessingFrame = false
                if let mask { self.lastMask = mask }
                if let cgImage { layer.contents = cgImage }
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
                onCancel: { [weak self] in self?.performCancelWithConfirm() })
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
            onCancel: { [weak self] in self?.performCancelWithConfirm() })
        let hosting = NSHostingView(rootView: pill)
        hosting.frame = NSRect(origin: .zero, size: Self.hudSize)
        panel.contentView = hosting

        return panel
    }

    /// Same "stop, then open the finished project" flow as the menu bar's "Стоп" button —
    /// routed through `viewModel.openEditorAfterStop` (wired by `MenuBarView`, which owns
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

    @State private var elapsed: Double = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 10) {
            Text(formattedElapsed)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()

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
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.black.opacity(0.78)))
        .onReceive(timer) { _ in elapsed = viewModel.currentElapsed() }
        .onAppear { elapsed = viewModel.currentElapsed() }
    }

    private var formattedElapsed: String {
        let total = max(0, Int(elapsed))
        return String(format: "%02d:%02d", total / 60, total % 60)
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

/// Opts a bundle of non-`Sendable` values into crossing a `@Sendable` closure boundary
/// explicitly, for the narrow case (`updateFrame`'s background-queue hop) where the
/// caller's own guards already establish nothing else touches them concurrently. Mirrors
/// `Recorder`'s own `UncheckedSendableBox` (internal to that module, so not reusable here).
private struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
