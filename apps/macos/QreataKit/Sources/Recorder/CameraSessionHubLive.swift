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
/// The session is kept RUNNING across the preview → recording transition. Its
/// `AVCaptureMovieFileOutput` is now attached ONCE, inside `reconfigure` (the same
/// `beginConfiguration`/`commitConfiguration` transaction as the device input), instead of
/// being added on-demand by `attachMovieOutput` at recording-start time — a live repro
/// with sub-step instrumentation found THAT on-demand `addOutput` (reconfiguring an
/// already-running, already-negotiated session) was where camera.mp4's ~9.4s start
/// latency actually lived: adding an output to a live session forces a graph/format
/// renegotiation. `attachMovieOutput` is now just a read of the pre-attached output — see
/// its own doc comment. This is still the same safe case `CameraTrackRecorderLive
/// .attachPreviewIfNeeded`'s doc comment established: reconfiguring a session's graph is
/// only dangerous while a movie output on it is ALREADY recording, never before.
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
    private let frameQueue = DispatchQueue(label: "recorder.camera.hub.videoData", qos: .userInitiated)

    private var currentInput: AVCaptureDeviceInput?
    private var currentDeviceID: String?
    private var movieOutput: AVCaptureMovieFileOutput?
    private var startGeneration = 0
    /// Structural immutability backstop — see `CaptureGraphLock`'s doc comment. Locked by
    /// `CameraTrackRecorderLive` for the entire span a recording is in progress; both
    /// `reconfigure` and `stop` below refuse to touch the session's graph while locked.
    private var graphLock = CaptureGraphLock()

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

    /// Raw camera frames for the recording writer.  The preview needs only a pixel buffer,
    /// but a rolling `AVAssetWriter` must retain AVFoundation's original timing metadata in
    /// the `CMSampleBuffer`.  Keeping this as a second callback means a recording can roll
    /// writers without ever reconfiguring or stopping the shared camera session.
    public var sampleBufferHandler: ((CMSampleBuffer) -> Void)? {
        get { frameDelegate.onSampleBuffer }
        set { frameDelegate.onSampleBuffer = newValue }
    }

    /// Non-nil (and running) only once the session has actually resolved a device.
    public var captureSession: AVCaptureSession? { isRunning ? session : nil }

    private init() {}

    /// Locks the session graph against any further `beginConfiguration`/`addOutput`/
    /// `removeOutput`/`addInput`/`removeInput` (or preview-layer construction) — called by
    /// `CameraTrackRecorderLive.beginRecording` right before `output.startRecording`, so the
    /// window during which the graph must stay immutable starts exactly when AVFoundation
    /// actually begins writing, not merely when `start()` was called.
    public func lockGraphForRecording() {
        graphLock.lockForRecording()
        FileLog.log("CameraSessionHubLive.lockGraphForRecording: capture graph locked")
    }

    /// Unlocks the session graph — called once a recording has fully stopped, or a start
    /// attempt failed before ever locking (idempotent either way).
    public func unlockGraphForRecording() {
        graphLock.unlockAfterRecording()
        FileLog.log("CameraSessionHubLive.unlockGraphForRecording: capture graph unlocked")
    }

    /// The single choke point every graph-mutating call in this type goes through first.
    /// Internal (not private) so `RecorderTests` can exercise this exact guard — the one
    /// that proves an effect toggle (or any other caller) cannot mutate the session graph
    /// while a recording is in progress — without needing real camera hardware. Returns
    /// `false` (and refuses LOUDLY, repeatedly, via `FileLog` — deliberately NOT
    /// `assertionFailure`/`precondition`, which would abort the process; this must degrade
    /// to "recording keeps working, mutation just doesn't happen" even in production, not
    /// crash the app) instead of ever letting the caller proceed.
    @discardableResult
    func assertGraphMutationAllowed(_ label: String) -> Bool {
        guard graphLock.mayMutate else {
            FileLog.log("CameraSessionHubLive.\(label): REFUSED — capture graph is locked for an in-progress recording")
            return false
        }
        return true
    }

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
    ///
    /// Movie-output pre-attach (perf fix): a live repro instrumented sub-steps and found
    /// `CameraSessionHubLive.attachMovieOutput`'s own `beginConfiguration`/`addOutput`/
    /// `commitConfiguration` — reconfiguring an ALREADY-RUNNING, already-negotiated
    /// session to add a SECOND output — was where camera.mp4's 9.4s start latency lived:
    /// adding an output to a live session forces AVFoundation to re-negotiate the active
    /// format/connection graph, which is exactly the "seconds, not milliseconds" cost a
    /// format renegotiation has. Since this hub owns exactly one `AVCaptureMovieFileOutput`
    /// for the process's whole lifetime anyway (see `attachMovieOutput`'s new doc comment),
    /// there is no reason to defer adding it until a recording actually starts: it's added
    /// HERE, in the same `beginConfiguration`/`commitConfiguration` transaction as the
    /// device input and video-data output, so the ONE negotiation this transaction forces
    /// already accounts for every output that will ever be attached. From then on,
    /// `attachMovieOutput()` is just a property read — no graph reconfiguration, no
    /// negotiation, no seconds-long stall.
    private func reconfigure(device: AVCaptureDevice, deviceID: String?) async throws {
        guard assertGraphMutationAllowed("reconfigure") else {
            throw RecordingError.deviceUnavailable("камера: session graph locked (recording in progress)")
        }
        let input = try AVCaptureDeviceInput(device: device)
        let previousInput = currentInput
        currentInput = input
        currentDeviceID = deviceID
        isRunning = true

        let output = videoDataOutput
        let delegate = frameDelegate
        let queue = frameQueue
        let movieOutputToAttach = movieOutput ?? AVCaptureMovieFileOutput()
        let hadMovieOutput = movieOutput != nil
        let box = UncheckedSendableBox((session: session, device: device, input: input, previousInput: previousInput,
                                         output: output, delegate: delegate, queue: queue,
                                         movieOutput: movieOutputToAttach))
        let movieOutputAttached: Bool = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            sessionQueue.async {
                let (session, device, input, previousInput, output, delegate, queue, movieOutput) = box.value
                let beginAt = CACurrentMediaTime()
                session.beginConfiguration()
                // `.high` negotiated the built-in FaceTime camera down to 1280×720 even
                // when a better mode was available on Continuity/external cameras. Pick
                // the highest native format that can sustain 30 fps, then make that input
                // format authoritative for the session.
                let bestFormat = device.formats
                    .filter { format in
                        format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
                    }
                    .max { lhs, rhs in
                        let l = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
                        let r = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
                        return Int64(l.width) * Int64(l.height) < Int64(r.width) * Int64(r.height)
                    }
                var selectedDimensions: CMVideoDimensions?
                if let bestFormat, (try? device.lockForConfiguration()) != nil {
                    device.activeFormat = bestFormat
                    selectedDimensions = CMVideoFormatDescriptionGetDimensions(bestFormat.formatDescription)
                    device.unlockForConfiguration()
                    // On macOS setting `activeFormat` itself makes the input format
                    // authoritative; unlike iOS, `.inputPriority` is not public here.
                } else {
                    session.sessionPreset = .high
                }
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
                var movieAttached = hadMovieOutput
                if !hadMovieOutput, !session.outputs.contains(movieOutput), session.canAddOutput(movieOutput) {
                    session.addOutput(movieOutput)
                    movieAttached = true
                }
                let afterAddOutputsAt = CACurrentMediaTime()
                session.commitConfiguration()
                let afterCommitAt = CACurrentMediaTime()
                if !session.isRunning {
                    session.startRunning()
                }
                let afterStartRunningAt = CACurrentMediaTime()
                if let selectedDimensions {
                    FileLog.log("CameraSessionHubLive.reconfigure: selected native format \(selectedDimensions.width)x\(selectedDimensions.height)@30")
                }
                FileLog.log(String(format: """
                    CameraSessionHubLive.reconfigure: addInput+addOutputs=%.0fms commitConfiguration=%.0fms \
                    startRunning=%.0fms movieOutputAttachedNow=%@
                    """, (afterAddOutputsAt - beginAt) * 1000, (afterCommitAt - afterAddOutputsAt) * 1000,
                    (afterStartRunningAt - afterCommitAt) * 1000, String(movieAttached)))
                continuation.resume(returning: movieAttached)
            }
        }
        if movieOutputAttached {
            movieOutput = movieOutputToAttach
        }
    }

    /// Returns the hub's ONE `AVCaptureMovieFileOutput` — pre-attached to the session by
    /// `reconfigure` above the first time the session was ever configured, not by this
    /// method. The caller (`CameraTrackRecorderLive`) is responsible for calling
    /// `startRecording(to:recordingDelegate:)` on the result; this method itself does no
    /// session graph work at all anymore (see `reconfigure`'s doc comment for why that
    /// used to cost seconds). `nil` only if the session was never successfully configured
    /// (i.e. `ensureRunning` never ran, or failed).
    public func attachMovieOutput() async -> AVCaptureMovieFileOutput? {
        guard isRunning else {
            FileLog.log("CameraSessionHubLive.attachMovieOutput: session not running, cannot attach")
            return nil
        }
        guard let movieOutput else {
            FileLog.log("CameraSessionHubLive.attachMovieOutput: no pre-attached movie output (session never configured?)")
            return nil
        }
        return movieOutput
    }

    /// Historically removed the movie output from the session after each recording so the
    /// idle preview wasn't carrying a recording output around; now the hub keeps its ONE
    /// `AVCaptureMovieFileOutput` attached for the process's whole lifetime (see
    /// `reconfigure`'s doc comment) — an `AVCaptureMovieFileOutput` is safely reusable
    /// across multiple `startRecording(to:)` calls once idle, so there is nothing left to
    /// detach between recordings. Kept as a no-op (rather than deleted) so
    /// `CameraTrackRecorderLive`'s call sites don't need to change, and so a future full
    /// teardown path has an obvious place to hang cleanup off if that ever changes.
    public func detachMovieOutput() {
        FileLog.log("CameraSessionHubLive.detachMovieOutput: no-op (movie output stays attached for reuse)")
    }

    /// Full teardown — stops the session and releases the device, so the camera privacy
    /// indicator actually goes dark. Only meant to be called when NOTHING wants the camera
    /// anymore (the launcher panel closed with no recording in progress) — never as part
    /// of the idle-preview → recording handoff, which is the whole point of this type.
    /// Awaitable so a caller that needs the device fully released before something else
    /// opens it (mirrors `SelfPreviewController.stop()`'s old contract) can rely on it.
    public func stop() async {
        guard isRunning else { return }
        guard assertGraphMutationAllowed("stop") else { return }
        isRunning = false
        let input = currentInput
        currentInput = nil
        currentDeviceID = nil
        // Full teardown also removes the pre-attached movie output (now kept attached for
        // the session's whole running lifetime — see `reconfigure`'s doc comment) so a
        // future `ensureRunning` starts from a completely clean session, exactly like
        // before this perf fix.
        let movieOutputToRemove = movieOutput
        movieOutput = nil
        frameDelegate.onFrame = nil
        frameDelegate.onSampleBuffer = nil
        let output = videoDataOutput
        let box = UncheckedSendableBox((session: session, input: input, output: output,
                                         movieOutput: movieOutputToRemove))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                let (session, input, output, movieOutput) = box.value
                session.stopRunning()
                session.beginConfiguration()
                if let input, session.inputs.contains(input) {
                    session.removeInput(input)
                }
                if session.outputs.contains(output) {
                    session.removeOutput(output)
                }
                if let movieOutput, session.outputs.contains(movieOutput) {
                    session.removeOutput(movieOutput)
                }
                session.commitConfiguration()
                continuation.resume()
            }
        }
    }

    private func resolveDevice(_ deviceID: String?) -> AVCaptureDevice? {
        CaptureDeviceSelectionPolicy.resolve(requestedID: deviceID,
                                             lookup: { AVCaptureDevice(uniqueID: $0) },
                                             defaultDevice: { AVCaptureDevice.default(for: .video) })
    }
}

/// Explicit source selection is a contract, not a preference.  Falling back to a default
/// device after the user selected a disconnected camera/microphone would silently record
/// the wrong source; only an absent selection is allowed to use the system default.
enum CaptureDeviceSelectionPolicy {
    static func resolve<Device>(requestedID: String?, lookup: (String) -> Device?,
                                defaultDevice: () -> Device?) -> Device? {
        if let requestedID { return lookup(requestedID) }
        return defaultDevice()
    }
}

/// `AVCaptureVideoDataOutputSampleBufferDelegate` shim for the hub's shared video-data
/// output — forwards each frame's pixel buffer to whichever consumer currently owns
/// `onFrame`. A plain `NSObject` (the delegate protocol requires one), kept separate from
/// the `@MainActor` hub since the delegate callback fires on `frameQueue`, not the main
/// actor.
private final class CameraHubFrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onSampleBuffer: ((CMSampleBuffer) -> Void)?

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                        from connection: AVCaptureConnection) {
        onSampleBuffer?(sampleBuffer)
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pixelBuffer)
    }
}
