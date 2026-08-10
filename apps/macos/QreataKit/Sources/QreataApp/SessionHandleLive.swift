import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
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
    private let configuration: RecordingConfiguration
    private let cameraID: String?
    private let micID: String?
    private let displayID: CGDirectDisplayID?
    private let store = ProjectStore()

    private var session: RecordingSession?
    private var moveTimer: Timer?
    private var clickMonitor: Any?
    private var camera: CameraTrackRecorderLive?

    /// The live camera capture session while recording, exposed for the preview bubble.
    public var cameraPreviewSession: AVCaptureSession? { camera?.captureSession }

    public init(configuration: RecordingConfiguration, cameraID: String? = nil, micID: String? = nil,
                displayID: CGDirectDisplayID? = nil) {
        self.configuration = configuration
        self.cameraID = cameraID
        self.micID = micID
        self.displayID = displayID
    }

    /// Ignores the passed-in `dimensions` — the real capture size depends on the live
    /// display's actual resolution, which is only known once the chosen display resolves
    /// here. The parameter exists purely to satisfy `SessionHandle`'s shape for fakes in
    /// tests.
    public func start(projectURL: URL, dimensions: Dimensions) async throws {
        try ensureScreenCaptureAccess()
        let display = try await resolveDisplay()
        let resolvedDimensions = configuration.dimensions(nativeWidth: display.width,
                                                           nativeHeight: display.height,
                                                           scaleFactor: display.scaleFactor)
        let screen = ScreenTrackRecorderLive(display: display, configuration: configuration,
                                             dimensions: resolvedDimensions)
        let camera = configuration.captureCamera ? CameraTrackRecorderLive(deviceID: cameraID) : nil
        self.camera = camera
        let mic = configuration.captureMic ? MicTrackRecorderLive(deviceID: micID) : nil
        let tracks = RecordingTracks(screen: screen, camera: camera, mic: mic)
        let session = RecordingSession(store: store, tracks: tracks, configuration: configuration)
        self.session = session

        try await session.start(projectURL: projectURL, dimensions: resolvedDimensions)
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
        guard !CGPreflightScreenCaptureAccess() else { return }
        _ = CGRequestScreenCaptureAccess()
        throw RecordingError.permissionDenied("screen")
    }

    /// Resolves the user-selected display (falling back to the main display if the
    /// selection is `nil` or no longer present among the shareable displays).
    private func resolveDisplay() async throws -> DisplayInfo {
        guard let displayID else { return try await DisplayInfo.mainDisplay() }
        let displays = try await DisplayInfo.allDisplays()
        if let match = displays.first(where: { $0.displayID == displayID }) {
            return match
        }
        return try await DisplayInfo.mainDisplay()
    }

    public func stop() async throws -> URL {
        stopCursorTracking()
        guard let session else { throw RecordingError.writerFailed("not started") }
        self.session = nil
        camera = nil
        return try await session.stop()
    }

    public func cancel() async {
        stopCursorTracking()
        guard let session else { return }
        self.session = nil
        camera = nil
        await session.cancel()
    }

    public func elapsed() -> Double {
        session?.elapsed() ?? 0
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
