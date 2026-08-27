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

/// Pure lifecycle state for an opt-in self-preview. AVFoundation startup is asynchronous,
/// so `stop()` can arrive before `ensureRunning` finishes. The generation makes that stale
/// completion observable, while `shouldTearDown` distinguishes dismissal from a handoff to
/// recording, which deliberately keeps the session warm for that recording start.
struct SelfPreviewLifecycle: Equatable {
    private(set) var generation = 0
    private var shouldStopSupersededStart = false
    private var ownsHubClaim = false

    mutating func beginStart() -> Int {
        generation += 1
        shouldStopSupersededStart = false
        ownsHubClaim = true
        return generation
    }

    /// Invalidates an idle-preview start and returns whether that preview still owned the
    /// hub's frame-handler slot. Repeated handoff notifications are expected from SwiftUI
    /// phase/onDisappear updates; only the first one may clear the slot, because after that
    /// it belongs to `CameraTrackRecorderLive`.
    @discardableResult
    mutating func releaseForRecording() -> Bool {
        let hadClaim = ownsHubClaim
        generation += 1
        shouldStopSupersededStart = false
        ownsHubClaim = false
        return hadClaim
    }

    /// Invalidates an idle-preview start and returns whether physical hub teardown still
    /// belongs to this controller. Once recording has taken the claim, a late SwiftUI
    /// `onDisappear` must not stop or disconnect the recording session.
    @discardableResult
    mutating func stop() -> Bool {
        let hadClaim = ownsHubClaim
        generation += 1
        shouldStopSupersededStart = true
        ownsHubClaim = false
        return hadClaim
    }

    func shouldTearDown(completedStartGeneration: Int) -> Bool {
        completedStartGeneration != generation && shouldStopSupersededStart
    }
}

enum SelfPreviewAction: Equatable {
    case start
    case releaseForRecording
    case stop

    static func resolve(phase: RecorderPhase, cameraEnabled: Bool,
                        previewEnabled: Bool) -> SelfPreviewAction {
        switch phase {
        case .preparing, .recording:
            return .releaseForRecording
        case .idle:
            return idleAction(cameraEnabled: cameraEnabled, previewEnabled: previewEnabled)
        case .error:
            return .stop
        }
    }

    private static func idleAction(cameraEnabled: Bool, previewEnabled: Bool) -> SelfPreviewAction {
        cameraEnabled && previewEnabled ? .start : .stop
    }
}

@MainActor
final class SelfPreviewController: ObservableObject {
    // Session/device ownership lives in `CameraSessionHubLive` (shared with
    // `CameraTrackRecorderLive`) — see that type's doc comment for the warm-start perf
    // story this replaces. This controller only tracks whether IT currently considers
    // itself the active consumer of that shared session, plus its own compositing state.
    private var currentDeviceID: String?
    @Published private(set) var isRunning = false
    /// Drives `LauncherIdleView`'s self-preview area: `.denied` renders the "Нет доступа к
    /// камере" placeholder + "Открыть настройки" instead of a permanently-blank preview.
    /// See this file's doc comment — the root cause `start(deviceID:)` used to paper over
    /// silently.
    @Published private(set) var authorization: SelfPreviewAuthorization = .unknown
    /// Guards against two overlapping `start(deviceID:)` calls (e.g. a rapid device-picker
    /// change while a `requestAccess` from the previous call is still in flight) racing
    /// each other's authorization checks — also invalidates any in-flight `start()` once
    /// `releaseForRecording()`/`stop()` supersedes it.
    private var lifecycle = SelfPreviewLifecycle()

    /// Non-nil (and running) only once `start(deviceID:)` has actually resolved a
    /// device. No longer used to build an `AVCaptureVideoPreviewLayer` (see
    /// `compositedFrame`'s doc comment for why) — kept for callers that only need to know
    /// a session exists.
    var captureSession: AVCaptureSession? { isRunning ? CameraSessionHubLive.shared.captureSession : nil }

    // MARK: - Virtual-background compositor (launcher preview)
    //
    // The idle panel's self-preview used to always show the raw camera feed, even when a
    // "Фон камеры" effect was selected — the effect only became visible once the camera
    // bubble appeared, after recording actually started. That's the SAME compositing math
    // `CameraPreviewWindowController` runs for the live bubble (`CameraEffectCompositor
    // .apply` + `PersonSegmentationLive`), just fed from this controller's own video-data
    // output instead of the recording session's.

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

    /// The current frame, published for the launcher's full-bleed video layer to draw —
    /// composited through the virtual-background pipeline when an `effect` is set, or the
    /// raw camera frame otherwise. Deliberately just a `CGImage` drawn via `Image
    /// (decorative:)`/a plain `CALayer`, NOT an `AVCaptureVideoPreviewLayer` attached
    /// directly to `CameraSessionHubLive`'s session — a second live consumer of that
    /// capture graph's output connections is exactly the class of bug that starved the
    /// recording bubble of frames mid-recording before (see `CameraSessionHubLive`'s doc
    /// comment); reading frames through the hub's existing `frameHandler` callback instead
    /// keeps the capture graph itself untouched by this preview.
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
        let generation = lifecycle.beginStart()
        currentDeviceID = deviceID
        FileLog.log("SelfPreviewController.start: requesting hub session for deviceID=\(deviceID ?? "default")")

        // Warm-start (perf fix): the actual `AVCaptureSession`/device is owned by
        // `CameraSessionHubLive`, shared with `CameraTrackRecorderLive` — `ensureRunning`
        // resolves near-instantly when the hub is already running against this device
        // (e.g. right after a previous recording released it via `releaseForRecording()`),
        // and only pays full device negotiation when it's genuinely cold. This call is
        // also WHAT warms the hub in the first place: the launcher panel appearing calls
        // this, well before "Записать" is ever clicked.
        Task {
            let session = await CameraSessionHubLive.shared.ensureRunning(deviceID: deviceID)
            guard generation == self.lifecycle.generation else {
                if self.lifecycle.shouldTearDown(completedStartGeneration: generation) {
                    await CameraSessionHubLive.shared.stop()
                }
                return
            }
            switch CameraSessionHubLive.shared.authorization {
            case .authorized:
                self.authorization = .authorized
            case .denied:
                self.authorization = .denied
            case .unknown:
                break
            }
            guard session != nil, CameraSessionHubLive.shared.authorization == .authorized else {
                self.isRunning = false
                return
            }
            self.isRunning = true
            CameraSessionHubLive.shared.frameHandler = { [weak self] pixelBuffer in
                Task { @MainActor in self?.process(pixelBuffer) }
            }
            FileLog.log("SelfPreviewController.start: hub session running=true")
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

    /// Releases this controller's claim on the shared hub session WITHOUT stopping it —
    /// called from `RecorderViewModel.preRecordingHandoff` right before a real recording
    /// starts, so `CameraTrackRecorderLive` can pick the SAME already-negotiated, still-
    /// running session straight back up (warm) instead of this controller tearing the
    /// device down first and `CameraTrackRecorderLive` paying full negotiation again from
    /// cold — the exact double-negotiation `CameraSessionHubLive`'s doc comment describes.
    /// Synchronous: there is no hardware teardown to await here, just handing off which
    /// consumer owns the hub's single frame slot.
    func releaseForRecording() {
        FileLog.log("SelfPreviewController.releaseForRecording: called (isRunning=\(isRunning))")
        let hadHubClaim = lifecycle.releaseForRecording()
        isRunning = false
        currentDeviceID = nil
        compositedFrame = nil
        if hadHubClaim {
            CameraSessionHubLive.shared.frameHandler = nil
        } else {
            FileLog.log("SelfPreviewController.releaseForRecording: no preview claim; preserving recording frame handler")
        }
    }

    /// Fully stops AND releases the physical camera device — used when the launcher panel
    /// itself is closing with no recording about to start (privacy: the camera indicator
    /// light must actually go dark). Awaitable so a caller that needs the device released
    /// before something else opens it can rely on it. A second `stop()` call while the
    /// first is still in flight resolves immediately: `isRunning` flips to `false`
    /// synchronously before the async teardown is even awaited, so the guard below catches
    /// it — no double-teardown, no deadlock.
    func stop() async {
        FileLog.log("SelfPreviewController.stop: called (isRunning=\(isRunning))")
        let hadHubClaim = lifecycle.stop()
        isRunning = false
        currentDeviceID = nil
        compositedFrame = nil
        guard hadHubClaim else {
            FileLog.log("SelfPreviewController.stop: no preview claim; preserving recording session")
            return
        }
        CameraSessionHubLive.shared.frameHandler = nil
        await CameraSessionHubLive.shared.stop()
    }

    /// Processes one live frame from the hub's `frameHandler` into `compositedFrame` —
    /// through `CameraEffectCompositor.apply(...)` + `PersonSegmentationLive` when an
    /// `effect` is selected (same pipeline `CameraPreviewWindowController` uses for the
    /// live recording bubble), or as a plain passthrough `CGImage` otherwise, so the
    /// full-bleed launcher preview always has a frame to draw without ever touching
    /// `AVCaptureVideoPreviewLayer`/the capture session's own connections. A no-op while a
    /// previous frame is still being processed (backpressure: drop rather than queue).
    private func process(_ pixelBuffer: CVPixelBuffer) {
        guard !isProcessingFrame else { return }
        isProcessingFrame = true
        frameIndex += 1
        let currentEffect = effect
        let recomputeMask = currentEffect != nil && (lastMask == nil || frameIndex.isMultiple(of: 2))
        let input = UncheckedSendableBox((pixelBuffer: pixelBuffer, effect: currentEffect,
                                          cachedMask: lastMask, seg: segmentation))
        let context = ciContext

        frameProcessingQueue.async { [weak self] in
            let (pixelBuffer, effect, cachedMask, seg) = input.value
            let source = CIImage(cvPixelBuffer: pixelBuffer)
            var mask = cachedMask
            let output: CIImage
            if let effect {
                if recomputeMask {
                    mask = seg.mask(for: pixelBuffer)
                }
                output = CameraEffectCompositor.apply(effect, to: source, mask: mask)
            } else {
                mask = nil
                output = source
            }
            let cgImage = context.createCGImage(output, from: output.extent)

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

}
