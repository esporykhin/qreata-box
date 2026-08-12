import AVFoundation
import Foundation
import QuartzCore

/// Camera authorization state, coarse — mirrors the launcher's own `SelfPreviewAuthorization`
/// (QreataApp) but lives here so this hub (Recorder module) doesn't need a QreataApp
/// dependency. `.unknown` while a `requestAccess` is in flight.
public enum CameraHubAuthorization: Equatable {
    case unknown
    case authorized
    case denied
}

/// Single shared owner of the ONE physical camera `AVCaptureSession` used by BOTH the
/// launcher's live self-preview (`SelfPreviewController`) and an active recording
/// (`CameraTrackRecorderLive`).
///
/// ROOT CAUSE this fixes: before this type existed, `SelfPreviewController` and
/// `CameraTrackRecorderLive` each built and tore down their OWN `AVCaptureSession` — every
/// "Записать" click paid full camera device negotiation TWICE in a row: tear down the
/// idle-panel preview session, THEN build and negotiate a brand-new recording session from
/// scratch. A live repro (`20260812-111043.qreataproj`) measured ~13s of dead camera-start
/// time from exactly this (`attachPreviewIfNeeded: begin` → `session started OK` spanned
/// 23s total). This hub owns exactly one `AVCaptureSession`; consumers attach/detach
/// OUTPUTS on it instead of tearing down/rebuilding the whole capture graph, so the device
/// negotiation (`addInput` + `startRunning`) happens at most once per camera-device
/// selection, not once per recording.
///
/// The session is kept RUNNING across the preview → recording transition —
/// `attachMovieOutput` only adds an `AVCaptureMovieFileOutput` to the already-negotiated,
/// already-running session. That's the SAME safe case `CameraTrackRecorderLive
/// .attachPreviewIfNeeded`'s doc comment already established at length: reconfiguring an
/// session's graph (`beginConfiguration`/`addOutput`/`commitConfiguration`) is only
/// dangerous while a movie output on it is ALREADY recording — adding one output before
/// `startRecording` is ever called is the documented-safe ordering, not the hazard.
///
/// `@MainActor`, one instance (`shared`) for the whole process — there is exactly one
/// physical camera in play at a time, and only one consumer (idle preview OR an active
/// recording, never both — recording always fully owns the device once it starts).
@MainActor
public final class CameraSessionHubLive {
    public static let shared = CameraSessionHubLive()

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "recorder.camera.hub.session")
    private let videoDataOutput = AVCaptureVideoDataOutput()
    private let frameDelegate = CameraHubFrameDelegate()
    private let frameQueue = DispatchQueue(label: "recorder.camera.hub.videoData")

    private var currentInput: AVCaptureDeviceInput?
    private var currentDeviceID: String?
    private var movieOutput: AVCaptureMovieFileOutput?
    private var startGeneration = 0

    public private(set) var isRunning = false
    public private(set) var authorization: CameraHubAuthorization = .unknown

    /// Fed every live BGRA frame while the session is running, regardless of which
    /// consumer currently cares (the idle self-preview compositor, or the recording
    /// bubble compositor). Exactly one consumer is ever active at a time (see this type's
    /// doc comment) — a single replaceable slot is enough, no multicast needed.
    public var frameHandler: ((CVPixelBuffer) -> Void)? {
        get { frameDelegate.onFrame }
        set { frameDelegate.onFrame = newValue }
    }

    /// Non-nil (and running) only once the session has actually resolved a device.
    public var captureSession: AVCaptureSession? { isRunning ? session : nil }

    private init() {}

    /// Idempotent, fire-and-forget warm start — call as soon as the camera is known to be
    /// wanted (the launcher panel appearing) so device negotiation is paid BEFORE
    /// "Записать" is ever clicked, not during it. A no-op if already running against the
    /// same device. Denied/undetermined authorization just logs and leaves `isRunning ==
    /// false`; the caller finds out via `authorization`.
    public func warmStart(deviceID: String?) {
        Task { await ensureRunning(deviceID: deviceID) }
    }

    /// Ensures the session is running against `deviceID` (`nil` = system default),
    /// (re)configuring it if needed, and returns it once ready — `nil` if authorization is
    /// denied or the device can't be opened. Awaitable (unlike `warmStart`) for callers
    /// that must have the session before proceeding (`CameraTrackRecorderLive.start`) —
    /// the common case is this resolving near-instantly because `warmStart` already did
    /// the work while the launcher panel was open.
    @discardableResult
    public func ensureRunning(deviceID: String?) async -> AVCaptureSession? {
        if isRunning, currentDeviceID == deviceID {
            return session
        }
        startGeneration += 1
        let generation = startGeneration

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorization = .authorized
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard generation == startGeneration else { return nil }
            guard granted else {
                authorization = .denied
                return nil
            }
            authorization = .authorized
        case .denied, .restricted:
            authorization = .denied
            return nil
        @unknown default:
            authorization = .denied
            return nil
        }

        guard let device = resolveDevice(deviceID) else {
            FileLog.log("CameraSessionHubLive.ensureRunning: no camera device resolved for id=\(deviceID ?? "default")")
            return nil
        }

        let startedAt = CACurrentMediaTime()
        do {
            try await reconfigure(device: device, deviceID: deviceID)
        } catch {
            FileLog.log("CameraSessionHubLive.ensureRunning: failed to configure device: \(error.localizedDescription)")
            return nil
        }
        let elapsedMs = (CACurrentMediaTime() - startedAt) * 1000
        FileLog.log(String(format: "CameraSessionHubLive.ensureRunning: session ready in %.0fms (device=%@, reused=%@)",
                            elapsedMs, device.localizedName, currentDeviceID == deviceID ? "warm" : "cold"))
        return session
    }

    /// Tears down any existing input (if switching devices) and (re)builds the session
    /// against `device`, then starts it running — all on `sessionQueue`, mirroring
    /// `SelfPreviewController`/`CameraTrackRecorderLive`'s own isolation of blocking
    /// AVFoundation calls off the caller's thread.
    private func reconfigure(device: AVCaptureDevice, deviceID: String?) async throws {
        let input = try AVCaptureDeviceInput(device: device)
        let previousInput = currentInput
        currentInput = input
        currentDeviceID = deviceID
        isRunning = true

        let output = videoDataOutput
        let delegate = frameDelegate
        let queue = frameQueue
        let box = UncheckedSendableBox((session: session, input: input, previousInput: previousInput,
                                         output: output, delegate: delegate, queue: queue))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                let (session, input, previousInput, output, delegate, queue) = box.value
                session.beginConfiguration()
                session.sessionPreset = .high
                if let previousInput, session.inputs.contains(previousInput) {
                    session.removeInput(previousInput)
                }
                if session.canAddInput(input) {
                    session.addInput(input)
                }
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(delegate, queue: queue)
                if !session.outputs.contains(output), session.canAddOutput(output) {
                    session.addOutput(output)
                }
                session.commitConfiguration()
                if !session.isRunning {
                    session.startRunning()
                }
                continuation.resume()
            }
        }
    }

    /// Adds an `AVCaptureMovieFileOutput` to the ALREADY-RUNNING session and returns it —
    /// the caller (`CameraTrackRecorderLive`) is responsible for calling `startRecording(
    /// to:recordingDelegate:)` on the result. Must be called while the session is running
    /// (i.e. after `ensureRunning`) and BEFORE `startRecording` — never while a previous
    /// movie output on this session is still recording (see this type's doc comment on
    /// why that ordering is the one that matters).
    public func attachMovieOutput() async -> AVCaptureMovieFileOutput? {
        guard isRunning else {
            FileLog.log("CameraSessionHubLive.attachMovieOutput: session not running, cannot attach")
            return nil
        }
        if let movieOutput { return movieOutput }
        let output = AVCaptureMovieFileOutput()
        let box = UncheckedSendableBox((session: session, output: output))
        let added = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            sessionQueue.async {
                let (session, output) = box.value
                session.beginConfiguration()
                let canAdd = session.canAddOutput(output)
                if canAdd { session.addOutput(output) }
                session.commitConfiguration()
                continuation.resume(returning: canAdd)
            }
        }
        guard added else {
            FileLog.log("CameraSessionHubLive.attachMovieOutput: session refused movie output")
            return nil
        }
        movieOutput = output
        return output
    }

    /// Removes the movie output added by `attachMovieOutput` (if any) — called once
    /// recording has fully stopped — WITHOUT stopping the session itself, so the launcher
    /// preview can resume immediately off the still-running session/device.
    public func detachMovieOutput() {
        guard let movieOutput else { return }
        self.movieOutput = nil
        let box = UncheckedSendableBox((session: session, output: movieOutput))
        sessionQueue.async {
            let (session, output) = box.value
            session.beginConfiguration()
            if session.outputs.contains(output) {
                session.removeOutput(output)
            }
            session.commitConfiguration()
        }
    }

    /// Full teardown — stops the session and releases the device, so the camera privacy
    /// indicator actually goes dark. Only meant to be called when NOTHING wants the camera
    /// anymore (the launcher panel closed with no recording in progress) — never as part
    /// of the idle-preview → recording handoff, which is the whole point of this type.
    /// Awaitable so a caller that needs the device fully released before something else
    /// opens it (mirrors `SelfPreviewController.stop()`'s old contract) can rely on it.
    public func stop() async {
        guard isRunning else { return }
        isRunning = false
        let input = currentInput
        currentInput = nil
        currentDeviceID = nil
        movieOutput = nil
        frameDelegate.onFrame = nil
        let output = videoDataOutput
        let box = UncheckedSendableBox((session: session, input: input, output: output))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                let (session, input, output) = box.value
                session.stopRunning()
                session.beginConfiguration()
                if let input, session.inputs.contains(input) {
                    session.removeInput(input)
                }
                if session.outputs.contains(output) {
                    session.removeOutput(output)
                }
                session.commitConfiguration()
                continuation.resume()
            }
        }
    }

    private func resolveDevice(_ deviceID: String?) -> AVCaptureDevice? {
        guard let deviceID else { return AVCaptureDevice.default(for: .video) }
        return AVCaptureDevice(uniqueID: deviceID) ?? AVCaptureDevice.default(for: .video)
    }
}

/// `AVCaptureVideoDataOutputSampleBufferDelegate` shim for the hub's shared video-data
/// output — forwards each frame's pixel buffer to whichever consumer currently owns
/// `onFrame`. A plain `NSObject` (the delegate protocol requires one), kept separate from
/// the `@MainActor` hub since the delegate callback fires on `frameQueue`, not the main
/// actor.
private final class CameraHubFrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CVPixelBuffer) -> Void)?

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                        from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pixelBuffer)
    }
}
