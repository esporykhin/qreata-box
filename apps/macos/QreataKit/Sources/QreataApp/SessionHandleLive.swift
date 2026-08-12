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
/// polls the cursor at 60Hz — the same move-polling + click-monitor approach as
/// `qreata-smoke`'s `record` command (`NSEvent.mouseLocation` needs no permission;
/// clicks need Accessibility trust and are skipped when it isn't granted).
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
    private let displayID: CGDirectDisplayID?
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
    private var clickMonitor: Any?
    private var camera: CameraTrackRecorderLive?

    /// The live camera capture session while recording, exposed for the preview bubble.
    public var cameraPreviewSession: AVCaptureSession? { camera?.captureSession }

    public init(configuration: RecordingConfiguration, cameraID: String? = nil, micID: String? = nil,
                displayID: CGDirectDisplayID? = nil,
                cameraPreviewPresenter: ((AVCaptureSession?) -> Void)? = nil,
                cameraFrameSink: ((CVPixelBuffer) -> Void)? = nil) {
        self.configuration = configuration
        self.cameraID = cameraID
        self.micID = micID
        self.displayID = displayID
        self.cameraPreviewPresenter = cameraPreviewPresenter
        self.cameraFrameSink = cameraFrameSink
    }

    /// Ignores the passed-in `dimensions` — the real capture size depends on the live
    /// display's actual resolution, which is only known once the chosen display resolves
    /// here. The parameter exists purely to satisfy `SessionHandle`'s shape for fakes in
    /// tests.
    public func start(projectURL: URL, dimensions: Dimensions) async throws {
        Self.logger.info("start: begin")
        FileLog.log("SessionHandleLive.start: begin camera=\(configuration.captureCamera) mic=\(configuration.captureMic) displayID=\(displayID.map(String.init) ?? "nil")")

        do {
            try ensureScreenCaptureAccess()
        } catch {
            logFailure("ensureScreenCaptureAccess", error)
            throw error
        }
        Self.logger.info("start: screen capture preflight OK")
        FileLog.log("SessionHandleLive.start: screen capture preflight OK")

        let display: DisplayInfo
        do {
            display = try await resolveDisplay()
        } catch {
            logFailure("resolveDisplay", error)
            throw error
        }
        Self.logger.info("start: display resolved id=\(display.displayID, privacy: .public)")
        FileLog.log("SessionHandleLive.start: display resolved id=\(display.displayID) name=\(display.name) \(display.width)x\(display.height)")

        let resolvedDimensions = configuration.dimensions(nativeWidth: display.width,
                                                           nativeHeight: display.height,
                                                           scaleFactor: display.scaleFactor)
        let screen = ScreenTrackRecorderLive(display: display, configuration: configuration,
                                             dimensions: resolvedDimensions)
        FileLog.log("SessionHandleLive.start: screen track initialized")

        let camera = configuration.captureCamera ? CameraTrackRecorderLive(deviceID: cameraID) : nil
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
            camera.previewFrameHandler = cameraFrameSink
        }

        let mic = configuration.captureMic ? MicTrackRecorderLive(deviceID: micID) : nil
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

        do {
            try await session.start(projectURL: projectURL, dimensions: resolvedDimensions)
        } catch {
            logFailure("session.start", error)
            self.session = nil
            self.camera = nil
            throw error
        }
        Self.logger.info("start: session started")
        FileLog.log("SessionHandleLive.start: session started OK")
        startCursorTracking(for: session)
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

    /// Resolves the user-selected display (falling back to the main display if the
    /// selection is `nil` or no longer present among the shareable displays).
    private func resolveDisplay() async throws -> DisplayInfo {
        guard let displayID else { return try await DisplayInfo.mainDisplay() }
        let displays = try await DisplayInfo.allDisplays()
        FileLog.log("SessionHandleLive.resolveDisplay: \(displays.count) display(s) resolved, chosen id=\(displayID)")
        if let match = displays.first(where: { $0.displayID == displayID }) {
            return match
        }
        FileLog.log("SessionHandleLive.resolveDisplay: chosen id=\(displayID) not found among resolved displays, falling back to main")
        return try await DisplayInfo.mainDisplay()
    }

    public func stop() async throws -> URL {
        Self.logger.info("stop: begin")
        FileLog.log("SessionHandleLive.stop: begin")
        stopCursorTracking()
        guard let session else {
            FileLog.log("SessionHandleLive.stop: no active session")
            throw RecordingError.writerFailed("not started")
        }
        self.session = nil
        camera = nil
        do {
            let url = try await session.stop()
            Self.logger.info("stop: end")
            FileLog.log("SessionHandleLive.stop: end OK url=\(url.path)")
            return url
        } catch {
            logFailure("session.stop", error)
            throw error
        }
    }

    public func cancel() async {
        Self.logger.info("cancel: begin")
        FileLog.log("SessionHandleLive.cancel: begin")
        stopCursorTracking()
        guard let session else {
            FileLog.log("SessionHandleLive.cancel: no active session")
            return
        }
        self.session = nil
        camera = nil
        await session.cancel()
        Self.logger.info("cancel: end")
        FileLog.log("SessionHandleLive.cancel: end")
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

    public func updateCameraBackground(_ effect: CameraBackgroundEffect?) {
        session?.updateCameraBackground(effect)
    }

    public func feedCursorMove(t: Double, x: Double, y: Double) {
        session?.cursor.recordMove(t: t, x: x, y: y)
    }

    public func feedCursorClick(t: Double, x: Double, y: Double, down: Bool) {
        session?.cursor.recordClick(t: t, x: x, y: y, down: down)
    }

    /// Moves are polled unconditionally at 60Hz — no permission needed and no reliance on
    /// the global monitor actually firing. Clicks additionally need Accessibility trust.
    /// The closures below feed `session.cursor` directly (mirroring `qreata-smoke`'s
    /// `record` command) rather than routing through `self`'s actor-isolated methods, so
    /// they don't need to hop actor isolation from inside a `Timer`/event-monitor callback.
    private func startCursorTracking(for session: RecordingSession) {
        moveTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
            guard let point = Self.normalizedScreenPoint(NSEvent.mouseLocation) else { return }
            session.cursor.recordMove(t: session.elapsed(), x: point.x, y: point.y)
        }

        guard AXIsProcessTrusted() else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            guard let point = Self.normalizedScreenPoint(event.locationInWindow) else { return }
            session.cursor.recordClick(t: session.elapsed(), x: point.x, y: point.y,
                                       down: event.type == .leftMouseDown)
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

    /// Normalizes a screen-coordinate point (bottom-left origin) against the main screen's
    /// frame into the 0...1, top-left-origin space `cursor.json` expects.
    private nonisolated static func normalizedScreenPoint(_ point: CGPoint) -> (x: Double, y: Double)? {
        guard let frame = NSScreen.main?.frame, frame.width > 0, frame.height > 0 else { return nil }
        let x = (point.x - frame.minX) / frame.width
        let y = 1 - (point.y - frame.minY) / frame.height
        return (Double(x), Double(y))
    }
}
