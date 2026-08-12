import AVFoundation
import AppKit
import CoreImage
import EditModel
import Recorder
import RenderEngine
import SwiftUI

/// Lightweight, recording-INDEPENDENT camera preview for the idle launcher panel's
/// self-view — its own `AVCaptureSession` + `AVCaptureDeviceInput`, entirely separate
/// from `CameraTrackRecorderLive`'s session (the one a real recording uses). `start(
/// deviceID:)`/`stop()` are idempotent no-ops when already in the requested state, so
/// `LauncherView` can call them freely on every appear/disappear/phase/device change
/// without tracking whether it's "already running" itself.
///
/// Deliberately never active while a recording is in progress — `LauncherView` only
/// calls `start(deviceID:)` while `RecorderViewModel.phase == .idle`, so this session
/// never competes with the recording camera's own session for the device. Torn down
/// (`stop()`) whenever the launcher panel isn't showing the idle state at all, so the
/// camera indicator light doesn't stay lit for a popover the user has closed.
///
/// `Live`-ish: thin AVFoundation IO wrapper, excluded from the coverage gate (same
/// rationale as `CameraTrackRecorderLive`/`CameraPreviewWindowController`).
/// Camera authorization state as it matters to the self-preview UI — coarser than
/// `AVAuthorizationStatus` (folds `.restricted` into `.denied`, they render identically:
/// "нет доступа" + "Открыть настройки").
enum SelfPreviewAuthorization: Equatable {
    /// No decision yet — `start(deviceID:)` is mid-`requestAccess`.
    case unknown
    case authorized
    case denied
}

@MainActor
final class SelfPreviewController: ObservableObject {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "launcher.selfpreview.session")
    private var currentInput: AVCaptureDeviceInput?
    private var currentDeviceID: String?
    @Published private(set) var isRunning = false
    /// Drives `LauncherIdleView`'s self-preview area: `.denied` renders the "Нет доступа к
    /// камере" placeholder + "Открыть настройки" instead of a permanently-blank preview.
    /// See this file's doc comment — the root cause `start(deviceID:)` used to paper over
    /// silently.
    @Published private(set) var authorization: SelfPreviewAuthorization = .unknown
    /// Guards against two overlapping `start(deviceID:)` calls (e.g. a rapid device-picker
    /// change while a `requestAccess` from the previous call is still in flight) racing
    /// each other's authorization checks.
    private var startGeneration = 0

    /// Non-nil (and running) only once `start(deviceID:)` has actually resolved a
    /// device — `SelfPreviewLayerView` wraps this in an `AVCaptureVideoPreviewLayer`.
    var captureSession: AVCaptureSession? { isRunning ? session : nil }

    // MARK: - Virtual-background compositor (launcher preview)
    //
    // The idle panel's self-preview used to always show the raw camera feed, even when a
    // "Фон камеры" effect was selected — the effect only became visible once the camera
    // bubble appeared, after recording actually started. That's the SAME compositing math
    // `CameraPreviewWindowController` runs for the live bubble (`CameraEffectCompositor
    // .apply` + `PersonSegmentationLive`), just fed from this controller's own video-data
    // output instead of the recording session's.

    private let videoOutput = AVCaptureVideoDataOutput()
    private let frameDelegate = SelfPreviewFrameDelegate()
    private let frameProcessingQueue = DispatchQueue(label: "launcher.selfpreview.compositor")
    private let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: device) }
        return CIContext()
    }()
    private let segmentation = PersonSegmentationLive()
    private var effect: CameraBackgroundEffect?
    private var isProcessingFrame = false
    private var lastMask: CIImage?
    private var frameIndex = 0

    /// The current composited frame, published for `LauncherIdleView` to draw — non-nil
    /// only while `effect` is set and at least one frame has been through the compositor.
    /// `SelfPreviewLayerView` (the raw `AVCaptureVideoPreviewLayer` path) is used instead
    /// whenever this is `nil`.
    @Published private(set) var compositedFrame: CGImage?

    /// Selects (or clears) the virtual-background effect applied to the preview — called
    /// from `LauncherIdleView` whenever `viewModel.cameraBackground` changes. A no-op when
    /// the effect isn't actually changing; clears `compositedFrame` immediately when the
    /// effect is turned off so the plain preview layer takes back over without waiting on
    /// a stale composited frame to be overwritten.
    func setEffect(_ newEffect: CameraBackgroundEffect?) {
        guard effect != newEffect else { return }
        effect = newEffect
        lastMask = nil
        frameIndex = 0
        if newEffect == nil {
            compositedFrame = nil
        }
    }

    /// Starts (or, if already running against a different device, restarts) the preview
    /// session against `deviceID` (`nil` = system default camera). A no-op if already
    /// running against the SAME device — cheap to call on every SwiftUI `onChange`.
    ///
    /// ROOT CAUSE this authorization check fixes: this used to open the capture device
    /// directly, with no TCC check at all. `CameraTrackRecorderLive` only requests camera
    /// access at actual recording time — on a fresh install (permission state
    /// `.notDetermined`), the self-preview here would call `AVCaptureSession
    /// .startRunning()` against a device the process has no authorization for yet, which
    /// AVFoundation fails SILENTLY (no thrown error, no delegate callback — the session
    /// just never produces frames), so the preview area stayed permanently blank with
    /// nothing in the log to explain why.
    ///
    /// ROOT CAUSE this `phase` guard fixes (P0, live repro — frozen bubble frame mid-
    /// recording): this session and `CameraTrackRecorderLive`'s recording session can BOTH
    /// open the same physical camera device. When that happens, macOS starves one of the
    /// two `AVCaptureSession`s of frames — observed as the live bubble's frame delivery
    /// dying silently mid-recording (log showed `SelfPreviewController.start: opening
    /// device` firing seconds into an active `.recording` phase, right where the frame
    /// stream froze). `LauncherView.updateSelfPreview()` already only calls this while
    /// `phase == .idle`, but that guard lives in the CALLER — exactly the kind of
    /// "caller does the right thing" assumption that's one missed `onAppear`/re-entrant
    /// call away from silently reopening the camera. This method now refuses to open the
    /// device itself whenever `phase` isn't `.idle`/`.error`, regardless of what any caller
    /// passes as `deviceID` — the actual camera hardware is guarded here, not just at one
    /// call site.
    func start(deviceID: String?, phase: RecorderPhase) {
        guard Self.mayRun(phase) else {
            FileLog.log("SelfPreviewController.start: skipped (phase=\(Self.describe(phase)))")
            return
        }
        if isRunning, currentDeviceID == deviceID { return }
        startGeneration += 1
        let generation = startGeneration
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        FileLog.log("SelfPreviewController.start: authorizationStatus=\(Self.describe(status))")

        switch status {
        case .authorized:
            authorization = .authorized
            startSession(deviceID: deviceID)
        case .notDetermined:
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                FileLog.log("SelfPreviewController.start: requestAccess granted=\(granted)")
                guard generation == self.startGeneration else { return }
                if granted {
                    self.authorization = .authorized
                    self.startSession(deviceID: deviceID)
                } else {
                    self.authorization = .denied
                }
            }
        case .denied, .restricted:
            authorization = .denied
        @unknown default:
            authorization = .denied
        }
    }

    private nonisolated static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "notDetermined"
        @unknown default: "unknown"
        }
    }

    /// The only phases this preview session is ever allowed to actually open the camera in
    /// — `.idle` (the normal case) and `.error` (so the preview still works after a failed
    /// recording attempt, e.g. a screen-permission error that never touched the camera).
    /// `.preparing`/`.recording` both refuse: either a real recording is about to claim the
    /// camera, or already has it.
    private nonisolated static func mayRun(_ phase: RecorderPhase) -> Bool {
        switch phase {
        case .idle, .error: true
        case .preparing, .recording: false
        }
    }

    private nonisolated static func describe(_ phase: RecorderPhase) -> String {
        switch phase {
        case .idle: "idle"
        case .preparing: "preparing"
        case .recording: "recording"
        case .error: "error"
        }
    }

    private func startSession(deviceID: String?) {
        // Fire-and-forget teardown of whatever was running before — NOT awaited (`start`
        // itself stays synchronous, matching every call site's expectations), but still
        // correctly ordered ahead of the new session config below: both are enqueued onto
        // the same serial `sessionQueue`, which runs them in enqueue order regardless of
        // whether this teardown's own completion has been observed yet. The AWAITABLE
        // teardown callers actually need to block on (`preRecordingHandoff`, before a real
        // recording claims the camera) goes through the public `stop()` below instead.
        teardown(resume: nil)
        guard let device = resolveDevice(deviceID) else {
            FileLog.log("SelfPreviewController.start: no camera device resolved for id=\(deviceID ?? "default")")
            return
        }
        FileLog.log("SelfPreviewController.start: opening device name=\(device.localizedName)")
        do {
            let input = try AVCaptureDeviceInput(device: device)
            currentInput = input
            currentDeviceID = deviceID
            isRunning = true
            // `AVCaptureSession`/`AVCaptureDeviceInput` aren't `Sendable` — bundled into
            // one `@unchecked Sendable` box (mirrors `CameraPreviewWindow.swift`'s own
            // use of the same type) so `sessionQueue.async`'s closure can capture them
            // without a pile of individual opt-outs; nothing else touches `session`/
            // `input` concurrently while this is in flight.
            frameDelegate.onFrame = { [weak self] pixelBuffer in
                Task { @MainActor in self?.process(pixelBuffer) }
            }
            let output = videoOutput
            let delegate = frameDelegate
            let queue = frameProcessingQueue
            let box = UncheckedSendableBox((session: session, input: input, output: output,
                                             delegate: delegate, queue: queue))
            sessionQueue.async {
                let (session, input, output, delegate, queue) = box.value
                session.beginConfiguration()
                session.sessionPreset = .medium
                if session.canAddInput(input) {
                    session.addInput(input)
                }
                output.setSampleBufferDelegate(delegate, queue: queue)
                if session.canAddOutput(output) {
                    session.addOutput(output)
                }
                session.commitConfiguration()
                session.startRunning()
                FileLog.log("SelfPreviewController.start: session started running=\(session.isRunning)")
            }
        } catch {
            FileLog.log("SelfPreviewController.start: failed to open device: \(error.localizedDescription)")
        }
    }

    /// Stops the preview session and only returns once the teardown (`stopRunning` +
    /// `removeInput`, on `sessionQueue`) has actually finished — critical for
    /// `RecorderViewModel.preRecordingHandoff`, which needs the camera device fully
    /// released before a real recording tries to open it (see that property's doc
    /// comment). A second `stop()` call while the first is still in flight resolves
    /// immediately without waiting: `isRunning` flips to `false` synchronously, before
    /// the async teardown work is even enqueued, so the guard below catches it — no
    /// double-teardown, no deadlock.
    func stop() async {
        FileLog.log("SelfPreviewController.stop: called (isRunning=\(isRunning))")
        guard isRunning else { return }
        await withCheckedContinuation { continuation in
            teardown { continuation.resume() }
        }
    }

    /// Shared by `start()` (fire-and-forget, ordering-only via the serial queue) and
    /// `stop()` (awaited via `resume`). A no-op (immediately invoking `resume`, if given)
    /// when not currently running.
    private func teardown(resume: (@Sendable () -> Void)?) {
        guard isRunning else {
            resume?()
            return
        }
        isRunning = false
        let input = currentInput
        currentInput = nil
        currentDeviceID = nil
        frameDelegate.onFrame = nil
        compositedFrame = nil
        let output = videoOutput
        let box = UncheckedSendableBox((session: session, input: input, output: output))
        sessionQueue.async {
            let (session, input, output) = box.value
            session.stopRunning()
            session.beginConfiguration()
            if let input {
                session.removeInput(input)
            }
            session.removeOutput(output)
            session.commitConfiguration()
            resume?()
        }
    }

    /// Composites one live frame through the same `CameraEffectCompositor.apply(...)` +
    /// `PersonSegmentationLive` pipeline `CameraPreviewWindowController` uses for the live
    /// recording bubble — see this type's "Virtual-background compositor" doc comment.
    /// A no-op whenever no effect is selected (the raw `AVCaptureVideoPreviewLayer` handles
    /// that case on its own) or a previous frame is still being composited (backpressure:
    /// drop rather than queue).
    private func process(_ pixelBuffer: CVPixelBuffer) {
        guard let effect, !isProcessingFrame else { return }
        isProcessingFrame = true
        frameIndex += 1
        let recomputeMask = lastMask == nil || frameIndex.isMultiple(of: 2)
        let input = UncheckedSendableBox((pixelBuffer: pixelBuffer, effect: effect,
                                          cachedMask: lastMask, seg: segmentation))
        let context = ciContext

        frameProcessingQueue.async { [weak self] in
            let (pixelBuffer, effect, cachedMask, seg) = input.value
            var mask = cachedMask
            if recomputeMask {
                mask = seg.mask(for: pixelBuffer)
            }
            let source = CIImage(cvPixelBuffer: pixelBuffer)
            let composed = CameraEffectCompositor.apply(effect, to: source, mask: mask)
            let cgImage = context.createCGImage(composed, from: composed.extent)

            Task { @MainActor in
                guard let self else { return }
                self.isProcessingFrame = false
                if let mask { self.lastMask = mask }
                if let cgImage {
                    self.compositedFrame = cgImage
                }
            }
        }
    }

    private func resolveDevice(_ deviceID: String?) -> AVCaptureDevice? {
        guard let deviceID else { return AVCaptureDevice.default(for: .video) }
        return AVCaptureDevice(uniqueID: deviceID) ?? AVCaptureDevice.default(for: .video)
    }
}

/// Hosts an `AVCaptureVideoPreviewLayer` bound to `session` as the view's own layer, via
/// `NSViewRepresentable` — the launcher-panel counterpart to `CameraPreviewWindowController`'s
/// own preview layer, `PreviewPlayerView.PlayerLayerView`'s `AVPlayerLayer` sibling.
struct SelfPreviewLayerView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let layer = nsView.layer as? AVCaptureVideoPreviewLayer else { return }
        if layer.session !== session {
            layer.session = session
        }
    }
}

/// `AVCaptureVideoDataOutputSampleBufferDelegate` shim for `SelfPreviewController`'s own
/// video-data output — a plain `NSObject` (the delegate protocol requires one) that just
/// forwards each frame's pixel buffer to `onFrame`. Kept separate from the `@MainActor`
/// controller itself since the delegate callback fires on `frameProcessingQueue`, not the
/// main actor.
private final class SelfPreviewFrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CVPixelBuffer) -> Void)?

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                        from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pixelBuffer)
    }
}
