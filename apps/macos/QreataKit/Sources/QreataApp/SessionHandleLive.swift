import AppKit
import ApplicationServices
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
    private let store = ProjectStore()

    private var session: RecordingSession?
    private var moveTimer: Timer?
    private var clickMonitor: Any?

    public init(configuration: RecordingConfiguration, cameraID: String? = nil, micID: String? = nil) {
        self.configuration = configuration
        self.cameraID = cameraID
        self.micID = micID
    }

    /// Ignores the passed-in `dimensions` — the real capture size depends on the live
    /// display's actual resolution, which is only known once `DisplayInfo.mainDisplay()`
    /// resolves here. The parameter exists purely to satisfy `SessionHandle`'s shape for
    /// fakes in tests.
    public func start(projectURL: URL, dimensions: Dimensions) async throws {
        let display = try await DisplayInfo.mainDisplay()
        let resolvedDimensions = configuration.dimensions(nativeWidth: display.width,
                                                           nativeHeight: display.height,
                                                           scaleFactor: display.scaleFactor)
        let screen = ScreenTrackRecorderLive(display: display, configuration: configuration,
                                             dimensions: resolvedDimensions)
        let camera = configuration.captureCamera ? CameraTrackRecorderLive(deviceID: cameraID) : nil
        let mic = configuration.captureMic ? MicTrackRecorderLive(deviceID: micID) : nil
        let tracks = RecordingTracks(screen: screen, camera: camera, mic: mic)
        let session = RecordingSession(store: store, tracks: tracks, configuration: configuration)
        self.session = session

        try await session.start(projectURL: projectURL, dimensions: resolvedDimensions)
        startCursorTracking(for: session)
    }

    public func stop() async throws -> URL {
        stopCursorTracking()
        guard let session else { throw RecordingError.writerFailed("not started") }
        self.session = nil
        return try await session.stop()
    }

    public func cancel() async {
        stopCursorTracking()
        guard let session else { return }
        self.session = nil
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
