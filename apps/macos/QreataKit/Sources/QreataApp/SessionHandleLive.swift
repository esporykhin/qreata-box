import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import EditModel
import Foundation
import os
@preconcurrency import Recorder

/// Live `SessionHandle`: resolves the main display, builds the live track recorders
/// (screen always, camera/mic per `configuration`), drives a `RecordingSession`, and
/// polls the cursor at 60Hz. Accessibility grants a precise global click monitor; without
/// it, a pressed-button edge sampler still records clicks, so click highlight and automatic
/// zoom do not silently disappear from the resulting project.
///
/// `Live`-suffixed: excluded from the coverage gate, thin IO wrapper over
/// ScreenCaptureKit/AVFoundation/AppKit with no fake seam to unit test against.
@MainActor
public final class SessionHandleLive: SessionHandle {
    /// Mirrors `os.Logger` calls with plain-text lines in `~/Library/Logs/Qreata/qreata.log`
    /// (`FileLog`) at every stage — `os_log`/`Logger` output has been observed to not show
    /// up via `log show` on at least one machine that hit the "device unavailable" bug, so
    /// the file log is the reliable fallback for the next live repro.
    private static let logger = Logger(subsystem: "ru.qreata.studio", category: "session")

    private let configuration: RecordingConfiguration
    private let cameraID: String?
    private let micID: String?
    private let captureTarget: CaptureTarget?
    private let capturePrivacyPolicy: CapturePrivacyPolicy
    /// Shows/hides the floating camera preview bubble — the SAME closure instance
    /// `RecorderViewModel` owns as `cameraPreviewPresenter` (wired through by
    /// `QreataApp`'s `sessionFactory`). Presenting now happens from inside `start()`
    /// (via `CameraTrackRecorderLive.previewAttachment`, called before movie recording
    /// begins — see that property's doc comment for why), NOT from the view model after
    /// `start()` returns; `RecorderViewModel` still calls it directly with `nil` on
    /// stop/cancel to hide.
    private let cameraPreviewPresenter: ((AVCaptureSession?) -> Void)?
    /// The SAME closure instance `RecorderViewModel` owns as `cameraFrameSink` — wired to
    /// `CameraTrackRecorderLive.previewFrameHandler` in `start()`, exactly like
    /// `cameraPreviewPresenter` is wired to `previewAttachment`.
    private let cameraFrameSink: ((CVPixelBuffer) -> Void)?
    private let store = ProjectStore()

    private var session: RecordingSession?
    private var moveTimer: Timer?
    private var healthTimer: Timer?
    private var liveHealth: LiveCaptureHealth?
    private var healthDestinationURL: URL?
    private var healthSnapshotHandler: ((CaptureHealthSnapshot) -> Void)?
    private var clickMonitor: Any?
    private var screen: ScreenTrackRecorderLive?
    private var camera: CameraTrackRecorderLive?
    private var screenStallWatchdog = ScreenStallWatchdog()
    /// Geometry of the exact display selected for this recording. `NSEvent.mouseLocation`
    /// is global desktop space, not necessarily the main display's space.
    private var elementPrivacyProvider: ScreenElementPrivacyProviding?
    private var annotationProvider: ScreenAnnotationProviding?
    private var cursorCaptureGeometry: CursorCaptureGeometry?

    /// Held for the duration of a recording so macOS doesn't put the display/system to sleep
    /// mid-capture — the most likely reason the real incident's ScreenCaptureKit stream died
    /// at ~6.3 minutes into a 15.6-minute recording on a laptop with no external power
    /// keeping it awake. `ProcessInfo.beginActivity`/`endActivity` (not a raw `IOPMAssertion`)
    /// because it's the documented, sandbox-safe way to express "this app needs the system
    /// to stay awake for a bounded activity" without hand-rolling assertion-ID bookkeeping —
    /// every consumer screen recorder (QuickTime included) relies on the same mechanism, and
    /// unlike a manual `IOPMAssertionCreateWithName`, a leaked `beginActivity` token still
    /// gets reclaimed if the process dies unexpectedly instead of pinning the system awake
    /// forever.
    private var powerAssertionToken: NSObjectProtocol?

    /// The most recent recording's non-fatal warning (screen died mid-recording but camera/
    /// mic — or the whole session — still produced something usable), mirroring
    /// `RecordingSession.lastStopWarning`. `nil` after a clean stop, and whenever nothing has
    /// been recorded yet.
    public private(set) var lastRecordingWarning: String?

    /// The live camera capture session while recording, exposed for the preview bubble.
    public var cameraPreviewSession: AVCaptureSession? { camera?.captureSession }

    public init(configuration: RecordingConfiguration, cameraID: String? = nil, micID: String? = nil,
                displayID: CGDirectDisplayID? = nil,
                captureTarget: CaptureTarget? = nil,
                capturePrivacyPolicy: CapturePrivacyPolicy? = nil,
                cameraPreviewPresenter: ((AVCaptureSession?) -> Void)? = nil,
                cameraFrameSink: ((CVPixelBuffer) -> Void)? = nil) {
        self.configuration = configuration
        self.cameraID = cameraID
        self.micID = micID
        // `displayID` is an old external initializer surface. If it is supplied, it is an
        // explicit target and must obey strict no-fallback semantics too.
        self.captureTarget = captureTarget ?? configuration.captureTarget ??
            displayID.map { .display(CaptureDisplayTarget(displayID: $0)) }
        self.capturePrivacyPolicy = capturePrivacyPolicy ?? configuration.capturePrivacyPolicy
        self.cameraPreviewPresenter = cameraPreviewPresenter
        self.cameraFrameSink = cameraFrameSink
    }

    /// Ignores the passed-in `dimensions` — the real capture size depends on the live
    /// display's actual resolution, which is only known once the chosen display resolves
    /// here. The parameter exists purely to satisfy `SessionHandle`'s shape for fakes in
    /// tests.
    public func start(projectURL: URL, dimensions: Dimensions) async throws {
        Self.logger.info("start: begin")
        FileLog.log("SessionHandleLive.start: begin camera=\(configuration.captureCamera) mic=\(configuration.captureMic) target=\(String(describing: captureTarget))")

        // Acquired before anything else so the system can't fall asleep partway through
        // display resolution/track startup either, not just during the recording itself.
        // Released on every failure path below, and in `stop()`/`cancel()`.
        acquirePowerAssertion()

        if configuration.mode == .cameraOnly {
            do {
                try await startCameraOnly(projectURL: projectURL)
                return
            } catch {
                releasePowerAssertion()
                logFailure("startCameraOnly", error)
                self.session = nil
                self.camera = nil
                self.liveHealth = nil
                self.healthDestinationURL = nil
                throw error
            }
        }

        do {
            try ensureScreenCaptureAccess()
        } catch {
            releasePowerAssertion()
            logFailure("ensureScreenCaptureAccess", error)
            throw error
        }
        Self.logger.info("start: screen capture preflight OK")
        FileLog.log("SessionHandleLive.start: screen capture preflight OK")

        let captureSourceFactory = ScreenCaptureSourceFactory(target: captureTarget,
                                                              privacy: capturePrivacyPolicy)
        let captureSource: LiveCaptureSource
        do {
            // This first resolution provides source-aware output and cursor geometry. The
            // screen recorder resolves the SAME factory again immediately before writer
            // creation and on SCK restart, so this is not a stale authorization decision.
            captureSource = try await captureSourceFactory.resolve()
        } catch {
            releasePowerAssertion()
            logFailure("resolveCaptureSource", error)
            throw error
        }
        cursorCaptureGeometry = CursorCaptureGeometry(frame: captureSource.cursorFrame.cgRect)
        FileLog.log("SessionHandleLive.start: source resolved \(captureSource.widthInPoints)x\(captureSource.heightInPoints) cursor=\(captureSource.cursorFrame)")

        let resolvedDimensions = configuration.dimensions(nativeWidth: captureSource.widthInPoints,
                                                           nativeHeight: captureSource.heightInPoints,
                                                           scaleFactor: captureSource.backingScaleFactor)
        let healthTracks: [CaptureTrack] = [.screen, .systemAudio]
            + (configuration.captureCamera ? [.camera] : [])
            + (configuration.captureMic ? [.microphone] : [])
        let healthPolicy = CaptureHealthPolicy(screenBitrate: configuration.videoBitrate,
                                               cameraBitrate: configuration.captureCamera ? 10_000_000 : nil,
                                               microphoneBitrate: configuration.captureMic ? RecordingConfiguration.audioBitrate : nil,
                                               systemAudioBitrate: RecordingConfiguration.audioBitrate)
        do {
            // This is deliberately before any `AVAssetWriter` construction. A critical
            // destination volume produces an actionable localized error instead of a take
            // that dies minutes later with an opaque writer failure.
            try CaptureDiskSafety.preflight(destination: projectURL, tracks: healthTracks,
                                            policy: healthPolicy)
        } catch {
            releasePowerAssertion()
            logFailure("diskPreflight", error)
            throw error
        }
        let liveHealth = LiveCaptureHealth(tracks: healthTracks, policy: healthPolicy)
        let healthReporter: @Sendable (CaptureHealthEvent) -> Void = { event in
            liveHealth.observe(event)
        }
        let screen = ScreenTrackRecorderLive(captureSourceFactory: captureSourceFactory, configuration: configuration,
                                             dimensions: resolvedDimensions)
        if let elementPrivacyProvider { await screen.setElementPrivacyProvider(elementPrivacyProvider) }
        if let annotationProvider { await screen.setAnnotationProvider(annotationProvider) }
        screen.setHealthReporter(healthReporter)
        self.screen = screen
        screenStallWatchdog = ScreenStallWatchdog()
        FileLog.log("SessionHandleLive.start: screen track initialized")

        let camera = configuration.captureCamera ? CameraTrackRecorderLive(deviceID: cameraID) : nil
        camera?.setHealthReporter(healthReporter)
        self.camera = camera
        FileLog.log("SessionHandleLive.start: camera track \(camera == nil ? "skipped" : "initialized") deviceID=\(cameraID ?? "default")")
        // Wired here (before `session.start()`, i.e. before the camera track's own
        // `start()`/`beginRecording()` runs) so `CameraTrackRecorderLive` can call it BEFORE
        // `output.startRecording` — see `previewAttachment`'s doc comment for why that
        // ordering fixes the confirmed "camera.mp4 always ~0.3s" bug.
        if let camera, let cameraPreviewPresenter {
            camera.previewAttachment = { session in
                cameraPreviewPresenter(session)
            }
        }
        if let camera, let cameraFrameSink {
            camera.previewFrameHandler = { pixelBuffer in
                // This callback is fed directly by AVCaptureVideoDataOutput and is the
                // same frame the user can see in the floating bubble. Treat it as an
                // independent source heartbeat so writer rotation/backpressure can never
                // manufacture a "camera stopped" banner while live preview is moving.
                healthReporter(.heartbeat(.camera))
                cameraFrameSink(pixelBuffer)
            }
        }

        let mic = configuration.captureMic ? MicTrackRecorderLive(deviceID: micID) : nil
        mic?.setHealthReporter(healthReporter)
        FileLog.log("SessionHandleLive.start: mic track \(mic == nil ? "skipped" : "initialized") deviceID=\(micID ?? "default")")

        // `nil` (the common case — `cursorEnabled` defaults `true`) leaves the editor's
        // own default untouched; only an explicit opt-out needs a concrete layer, since
        // `CursorLayerLogic.effective(nil)` already reads as enabled.
        let initialCursorLayer: CursorLayer? = configuration.cursorEnabled ? nil : CursorLayer(enabled: false)

        // Seeds `edit.json`'s initial camera layer with the shape chosen in the launcher
        // (`configuration.cameraShape` — see its doc comment) plus whatever background
        // effect was chosen before recording started (sensible defaults for position/size —
        // centered-ish bottom-right, mirrors `CameraSection`'s own default in the editor).
        // Built here (not left to `RecordingSession.updateCameraBackground`'s own hardcoded
        // `.circle` fallback) so the shape survives even when no background effect was
        // picked — previously a recording with no background always started `.circle`
        // regardless of the launcher's shape picker.
        let initialCameraLayer: CameraLayer? = camera != nil
            ? CameraLayer(enabled: true, shape: configuration.cameraShape, x: 85, y: 85, size: 20,
                          hiddenRanges: [], background: configuration.cameraBackground)
            : nil

        let tracks = RecordingTracks(screen: screen, camera: camera, mic: mic)
        let session = RecordingSession(store: store, tracks: tracks, configuration: configuration,
                                       initialCameraLayer: initialCameraLayer,
                                       initialCursorLayer: initialCursorLayer)
        self.session = session
        self.liveHealth = liveHealth
        self.healthDestinationURL = projectURL

        do {
            try await session.start(projectURL: projectURL, dimensions: resolvedDimensions)
        } catch {
            releasePowerAssertion()
            logFailure("session.start", error)
            self.session = nil
            self.screen = nil
            self.camera = nil
            self.liveHealth = nil
            self.healthDestinationURL = nil
            cursorCaptureGeometry = nil
            throw error
        }
        Self.logger.info("start: session started")
        FileLog.log("SessionHandleLive.start: session started OK")
        startCursorTracking(for: session)
        startHealthPolling()
    }

    /// Camera-only capture deliberately avoids ScreenCaptureKit entirely. The camera
    /// writer is assigned the project's primary `.screen` role/file so every existing
    /// editor, timeline and exporter consumer can treat it as the main video without a
    /// synthetic screen recording or a second encoded copy.
    private func startCameraOnly(projectURL: URL) async throws {
        FileLog.log("SessionHandleLive.startCameraOnly: begin format=\(configuration.cameraCanvasFormat.rawValue)")
        let dimensions = configuration.cameraOnlyDimensions
        let healthTracks: [CaptureTrack] = [.camera] + (configuration.captureMic ? [.microphone] : [])
        let healthPolicy = CaptureHealthPolicy(screenBitrate: 0,
                                               cameraBitrate: 10_000_000,
                                               microphoneBitrate: configuration.captureMic ? RecordingConfiguration.audioBitrate : nil,
                                               systemAudioBitrate: 0)
        try CaptureDiskSafety.preflight(destination: projectURL, tracks: healthTracks, policy: healthPolicy)

        let liveHealth = LiveCaptureHealth(tracks: healthTracks, policy: healthPolicy)
        let healthReporter: @Sendable (CaptureHealthEvent) -> Void = { event in liveHealth.observe(event) }
        let primaryCamera = CameraTrackRecorderLive(deviceID: cameraID, logicalTrack: .screen,
                                                    healthTrack: .camera)
        primaryCamera.setHealthReporter(healthReporter)
        // In camera-only mode the preview controller switches from its compact circular
        // screen-recording bubble to a large canvas matching `cameraCanvasFormat`.
        if let cameraPreviewPresenter {
            primaryCamera.previewAttachment = { session in cameraPreviewPresenter(session) }
        }
        if let cameraFrameSink {
            primaryCamera.previewFrameHandler = { pixelBuffer in
                healthReporter(.heartbeat(.camera))
                cameraFrameSink(pixelBuffer)
            }
        }
        self.camera = primaryCamera

        let mic = configuration.captureMic ? MicTrackRecorderLive(deviceID: micID) : nil
        mic?.setHealthReporter(healthReporter)
        let tracks = RecordingTracks(screen: primaryCamera, camera: nil, mic: mic)
        let recordingSession = RecordingSession(
            store: store,
            tracks: tracks,
            configuration: configuration,
            initialCameraLayer: nil,
            initialCursorLayer: CursorLayer(enabled: false)
        )
        self.session = recordingSession
        self.liveHealth = liveHealth
        self.healthDestinationURL = projectURL
        try await recordingSession.start(projectURL: projectURL, dimensions: dimensions)
        FileLog.log("SessionHandleLive.startCameraOnly: session started OK \(dimensions.width)x\(dimensions.height)")
        startHealthPolling()
    }

    /// Checked (and, if needed, requested) *before* anything here touches
    /// `SCShareableContent`. On this OS a denied/not-yet-granted screen-recording TCC state
    /// doesn't reliably surface from `SCShareableContent.current` as
    /// `SCStreamError.userDeclined` — it can land as a generic failure that used to get
    /// misclassified as `.deviceUnavailable` ("Устройство записи недоступно") instead of a
    /// permission error. Checking `CGPreflightScreenCaptureAccess()` up front sidesteps
    /// that mapping ambiguity entirely and guarantees the system permission prompt actually
    /// fires (via `CGRequestScreenCaptureAccess()`) instead of silently failing later.
    private func ensureScreenCaptureAccess() throws {
        let preflight = CGPreflightScreenCaptureAccess()
        FileLog.log("SessionHandleLive.ensureScreenCaptureAccess: preflight=\(preflight)")
        guard !preflight else { return }
        _ = CGRequestScreenCaptureAccess()
        throw RecordingError.permissionDenied("screen")
    }

    public func stop() async throws -> URL {
        Self.logger.info("stop: begin")
        FileLog.log("SessionHandleLive.stop: begin")
        stopCursorTracking()
        stopHealthPolling()
        guard let session else {
            FileLog.log("SessionHandleLive.stop: no active session")
            releasePowerAssertion()
            liveHealth = nil
            healthDestinationURL = nil
            throw RecordingError.writerFailed("not started")
        }
        self.session = nil
        screen = nil
        camera = nil
        do {
            let url = try await session.stop()
            lastRecordingWarning = session.lastStopWarning
            if let lastRecordingWarning {
                FileLog.log("SessionHandleLive.stop: end WITH WARNING url=\(url.path) warning=\(lastRecordingWarning)")
            } else {
                Self.logger.info("stop: end")
                FileLog.log("SessionHandleLive.stop: end OK url=\(url.path)")
            }
            releasePowerAssertion()
            liveHealth = nil
            healthDestinationURL = nil
            cursorCaptureGeometry = nil
            return url
        } catch {
            releasePowerAssertion()
            liveHealth = nil
            healthDestinationURL = nil
            cursorCaptureGeometry = nil
            logFailure("session.stop", error)
            throw error
        }
    }

    public func cancel() async {
        Self.logger.info("cancel: begin")
        FileLog.log("SessionHandleLive.cancel: begin")
        stopCursorTracking()
        stopHealthPolling()
        guard let session else {
            FileLog.log("SessionHandleLive.cancel: no active session")
            releasePowerAssertion()
            return
        }
        self.session = nil
        screen = nil
        camera = nil
        await session.cancel()
        liveHealth = nil
        healthDestinationURL = nil
        cursorCaptureGeometry = nil
        releasePowerAssertion()
        Self.logger.info("cancel: end")
        FileLog.log("SessionHandleLive.cancel: end")
    }

    /// `.idleDisplaySleepDisabled` + `.idleSystemSleepDisabled` cover the actual failure
    /// mode (macOS suspending capture because the display/system went idle); `.userInitiated`
    /// marks this as a foreground, user-driven activity rather than background maintenance
    /// work, which is what `ProcessInfo`'s activity-arbitration expects for something like a
    /// screen recording. A second `start()` calling this while a token is already held (which
    /// shouldn't happen — `RecorderViewModel`'s reentrancy guard prevents overlapping
    /// recordings) would just leak the first token; `releasePowerAssertion()` is idempotent
    /// so that's the only risk, not a crash.
    private func acquirePowerAssertion() {
        guard powerAssertionToken == nil else { return }
        powerAssertionToken = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated],
            reason: "Qreata recording in progress")
        Self.logger.info("power assertion: acquired")
        FileLog.log("SessionHandleLive.acquirePowerAssertion: acquired")
    }

    private func releasePowerAssertion() {
        guard let powerAssertionToken else { return }
        ProcessInfo.processInfo.endActivity(powerAssertionToken)
        self.powerAssertionToken = nil
        Self.logger.info("power assertion: released")
        FileLog.log("SessionHandleLive.releasePowerAssertion: released")
    }

    /// Logs a failed stage to both `os.Logger` and `FileLog`, including the underlying
    /// error's `String(describing:)` (not just `localizedDescription`) so the file log
    /// captures the full error detail (domain/code/userInfo) that `errorMessage(for:)`
    /// distills down to a short Russian phrase for the UI.
    private func logFailure(_ stage: String, _ error: Error) {
        Self.logger.error("start: \(stage, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        FileLog.log("SessionHandleLive.\(stage): failed: \(String(describing: error))")
    }

    public func elapsed() -> Double {
        session?.elapsed() ?? 0
    }

    public func pause() async {
        await session?.pause()
    }

    public func resume() async {
        await session?.resume()
    }

    public var isPaused: Bool {
        session?.isPaused ?? false
    }

    public func setElementPrivacyProvider(_ provider: ScreenElementPrivacyProviding) async {
        elementPrivacyProvider = provider
        await screen?.setElementPrivacyProvider(provider)
    }

    public func updatePrivacyRegions(_ regions: [PrivacyRegion]) async {
        await screen?.updatePrivacyRegions(regions)
    }

    public func setAnnotationProvider(_ provider: ScreenAnnotationProviding) async {
        annotationProvider = provider
        await screen?.setAnnotationProvider(provider)
    }

    public func updateCameraBackground(_ effect: CameraBackgroundEffect?) {
        session?.updateCameraBackground(effect)
    }

    public func setHealthSnapshotHandler(_ handler: @escaping (CaptureHealthSnapshot) -> Void) {
        healthSnapshotHandler = handler
        if let liveHealth {
            let free = healthDestinationURL.flatMap(CaptureDiskSafety.availableImportantUsageBytes)
            handler(liveHealth.tick(freeBytes: free))
        }
    }

    private func startHealthPolling() {
        // Starting/replacing the UI timer must not stop the newly-created monitor.
        // `stopHealthPolling()` is the terminal session operation used by stop/cancel;
        // calling it here used to mark every track `.stopped` before the first timer tick,
        // after which all real media observations were correctly ignored as "late".
        invalidateHealthTimer()
        let tick = { [weak self] in
            guard let self, let liveHealth = self.liveHealth else { return }
            let free = self.healthDestinationURL.flatMap(CaptureDiskSafety.availableImportantUsageBytes)
            let snapshot = liveHealth.tick(freeBytes: free)
            // A pause stops every sample on purpose (the element picker pauses too). Without
            // this the watchdog read it as a dead stream, rebuilt SCStream until its budget
            // ran out and left the screen track broken for the rest of the take.
            if self.isPaused {
                self.screenStallWatchdog = ScreenStallWatchdog()
            } else if self.screenStallWatchdog.observe(snapshot), let screen = self.screen {
                FileLog.log("CaptureHealth: sustained screen stall detected; requesting bounded stream rebuild")
                Task { await screen.recoverStalledStream() }
            }
            if !snapshot.issueTransitions.isEmpty {
                let transitions = snapshot.issueTransitions.map {
                    "\($0.kind.rawValue):\($0.issue.id)"
                }.joined(separator: ",")
                let tracks = snapshot.tracks.map {
                    "\($0.track.rawValue)=\($0.status.rawValue)/samples:\($0.sampleCount)"
                }.joined(separator: ",")
                FileLog.log("CaptureHealth: \(transitions) [\(tracks)]")
            }
            self.healthSnapshotHandler?(snapshot)
        }
        tick()
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in tick() }
        healthTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopHealthPolling() {
        invalidateHealthTimer()
        liveHealth?.stop()
    }

    private func invalidateHealthTimer() {
        healthTimer?.invalidate()
        healthTimer = nil
    }

    public func feedCursorMove(t: Double, x: Double, y: Double) {
        session?.cursor.recordMove(t: t, x: x, y: y)
    }

    public func feedCursorClick(t: Double, x: Double, y: Double, down: Bool) {
        session?.cursor.recordClick(t: t, x: x, y: y, down: down)
    }

    /// Moves are polled at 60Hz. When Accessibility is available, clicks use the precise
    /// global monitor; otherwise `NSEvent.pressedMouseButtons` supplies down/up edges from
    /// that same polling loop. Both paths write the exact same normalized timeline that
    /// preview and export consume.
    /// The closures below feed `session.cursor` directly (mirroring `qreata-smoke`'s
    /// `record` command) rather than routing through `self`'s actor-isolated methods, so
    /// they don't need to hop actor isolation from inside a `Timer`/event-monitor callback.
    private func startCursorTracking(for session: RecordingSession) {
        guard let geometry = cursorCaptureGeometry else {
            FileLog.log("SessionHandleLive.startCursorTracking: no display geometry; cursor track disabled")
            return
        }
        let clickPolling = CursorClickPolling(pressedMouseButtons: NSEvent.pressedMouseButtons)
        // Permission is only an eligibility signal. The decisive condition is whether
        // AppKit actually returned a monitor token; otherwise retain the polling
        // fallback instead of silently producing a movement-only cursor timeline.
        let installedMonitor: Any?
        if AXIsProcessTrusted() {
            installedMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                // `NSEvent.mouseLocation` is documented global desktop space; an event from a
                // global monitor has no owning window, so `locationInWindow` is not a stable
                // coordinate contract on multi-display setups.
                guard let point = geometry.normalizedPoint(NSEvent.mouseLocation) else { return }
                session.cursor.recordClick(t: session.elapsed(), x: point.x, y: point.y,
                                           down: event.type == .leftMouseDown)
            }
        } else {
            installedMonitor = nil
        }
        clickMonitor = installedMonitor
        let usePollingFallback = CursorClickPolling.usesPollingFallback(
            globalMonitorInstalled: installedMonitor != nil
        )
        moveTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
            let location = NSEvent.mouseLocation
            if let point = geometry.normalizedPoint(location) {
                session.cursor.recordMove(t: session.elapsed(), x: point.x, y: point.y)
            }

            guard usePollingFallback,
                  let down = clickPolling.transition(pressedMouseButtons: NSEvent.pressedMouseButtons),
                  let point = geometry.normalizedPoint(location) else {
                return
            }
            session.cursor.recordClick(t: session.elapsed(), x: point.x, y: point.y, down: down)
        }

        if usePollingFallback {
            FileLog.log("SessionHandleLive.startCursorTracking: global click monitor unavailable; using 60 Hz pressedMouseButtons click fallback")
        }
    }

    private func stopCursorTracking() {
        moveTimer?.invalidate()
        moveTimer = nil
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        clickMonitor = nil
    }

}
