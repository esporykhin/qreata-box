import AVFoundation
import CoreGraphics
import Foundation
import Recorder

/// State of the recording UI in the menu bar.
public enum RecorderPhase: Equatable {
    case idle
    case preparing
    case recording(started: Date)
    case error(String)
}

/// Coarse classification of an `.error` phase, so the UI can offer a targeted recovery
/// action (an "Открыть настройки" button) only when the failure is actually a screen-
/// recording permission problem, without the view re-parsing the Russian message string.
public enum RecordingErrorKind: Equatable {
    case permission
    case other
}

/// Seam between `RecorderViewModel` and the actual recording machinery. The live
/// implementation (`SessionHandleLive`) wraps `DisplayInfo` + `RecordingSession` + live
/// track recorders + cursor polling; tests substitute a fake so the view model can be
/// exercised without touching ScreenCaptureKit/AVFoundation.
@MainActor
public protocol SessionHandle: AnyObject {
    func start(projectURL: URL, dimensions: Dimensions) async throws
    func stop() async throws -> URL
    func cancel() async
    func elapsed() -> Double
    func feedCursorMove(t: Double, x: Double, y: Double)
    func feedCursorClick(t: Double, x: Double, y: Double, down: Bool)
    /// The live camera capture session while recording, for driving a preview bubble.
    /// `nil` when no camera track is active (or before/after recording).
    var cameraPreviewSession: AVCaptureSession? { get }
}

/// Drives the menu-bar recording flow: owns the current phase and recording options,
/// and delegates the actual capture work to an injected `SessionHandle`.
@MainActor
public final class RecorderViewModel: ObservableObject {
    @Published public var phase: RecorderPhase = .idle
    @Published public var preset: QualityPreset = .p1080
    @Published public var cameraEnabled = false
    @Published public var micEnabled = false
    @Published public var selectedCameraID: String?
    @Published public var selectedMicID: String?
    /// `nil` means the main display.
    @Published public var selectedDisplayID: CGDirectDisplayID?
    @Published public private(set) var lastProjectURL: URL?
    /// Set alongside `phase = .error(...)`; `nil` whenever `phase` isn't `.error`.
    @Published public private(set) var lastErrorKind: RecordingErrorKind?

    /// Shows/hides the floating camera preview bubble. Injected rather than called
    /// directly so the view model stays testable without AppKit; `QreataApp` wires the
    /// real panel-presenting implementation, passing this SAME closure through to
    /// `SessionHandleLive` (see its `cameraPreviewPresenter` init parameter) so that
    /// showing the bubble happens from inside the camera track's own `start()` — before
    /// movie recording begins, not after — instead of from here. This view model still
    /// calls it directly with `nil` on `stopRecording()`/`cancelRecording()` to hide it.
    ///
    /// Root cause this ordering fixes: showing the bubble via a `.recording`-phase-change
    /// trigger fired *after* `session.start()` returned meant the preview layer attached
    /// to the camera's `AVCaptureSession` while it was already recording, which
    /// reconfigures the capture graph and was silently finalizing `camera.mp4` at ~0.3s
    /// every time. Presenting it earlier (still after the session itself is running, just
    /// before the movie file starts) avoids disrupting an in-progress recording — because
    /// there isn't one yet.
    public var cameraPreviewPresenter: ((AVCaptureSession?) -> Void)?

    private let sessionFactory: (RecordingConfiguration) throws -> SessionHandle
    private let projectDirectory: URL
    private let now: () -> Date
    private var session: SessionHandle?

    /// Default location for recorded projects: `~/Movies/Qreata`. Overridable so tests
    /// never touch the real filesystem outside a temp directory.
    public nonisolated static var defaultProjectDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Movies")
            .appendingPathComponent("Qreata")
    }

    public init(sessionFactory: @escaping (RecordingConfiguration) throws -> SessionHandle,
                projectDirectory: URL = RecorderViewModel.defaultProjectDirectory,
                now: @escaping () -> Date = Date.init) {
        self.sessionFactory = sessionFactory
        self.projectDirectory = projectDirectory
        self.now = now
    }

    /// Creates `~/Movies/Qreata/<yyyyMMdd-HHmmss>.qreataproj`, starts the session, and
    /// moves to `.recording`. Any failure (directory creation, session factory, or the
    /// session's own `start`) lands in `.error` with a Russian message instead of throwing.
    public func startRecording() async {
        // Reentrancy guard: only idle/error phases may start a new recording. Without
        // this, a double-tap (or a second `Task { await viewModel.startRecording() }`
        // firing while the first is still mid-`await`) during `.preparing`/`.recording`
        // would race a second `sessionFactory`/`handle.start(...)` against the first —
        // e.g. two `SessionHandleLive`s fighting over the same camera/screen devices.
        switch phase {
        case .preparing, .recording:
            return
        case .idle, .error:
            break
        }

        phase = .preparing
        let configuration = RecordingConfiguration(preset: preset, fps: 30,
                                                    captureCamera: cameraEnabled,
                                                    captureMic: micEnabled)
        do {
            try FileManager.default.createDirectory(at: projectDirectory,
                                                     withIntermediateDirectories: true)
            let handle = try sessionFactory(configuration)
            let projectURL = projectDirectory.appendingPathComponent(projectFileName())
            // The live handle resolves the real capture dimensions itself (it needs
            // `DisplayInfo`, an async system call the view model must not depend on to stay
            // testable); this placeholder only exists to satisfy the protocol shape.
            try await handle.start(projectURL: projectURL, dimensions: Dimensions(width: 0, height: 0))
            session = handle
            lastErrorKind = nil
            phase = .recording(started: now())
            // Deliberately NOT calling `cameraPreviewPresenter?(handle.cameraPreviewSession)`
            // here anymore — see `cameraPreviewPresenter`'s doc comment for why. Showing the
            // bubble is now `SessionHandleLive`'s responsibility, from inside `start()`
            // (before `handle.start(...)` above even returns), so it isn't shown twice
            // (which would itself retrigger the graph-reconfiguration bug this fixes) or
            // shown too late.
        } catch {
            session = nil
            fail(with: error)
        }
    }

    /// Stops the active session and returns the finished project's URL. Returns `nil`
    /// (without touching `phase`/`lastProjectURL`) if nothing was recording.
    public func stopRecording() async -> URL? {
        guard let session else { return nil }
        self.session = nil
        // IMPORTANT: must run before `session.stop()` below, not after. The preview bubble's
        // `AVCaptureVideoPreviewLayer` shares the camera's `AVCaptureSession`; hiding it here
        // detaches the layer from that session (see `CameraPreviewWindowController.hide()`)
        // before the camera track's own `stop()` runs, to rule out the preview layer keeping
        // the session's capture graph busy during a stop-hang repro.
        cameraPreviewPresenter?(nil)
        do {
            let url = try await session.stop()
            lastProjectURL = url
            lastErrorKind = nil
            phase = .idle
            return url
        } catch {
            fail(with: error)
            return nil
        }
    }

    /// Discards the active session without producing a project.
    public func cancelRecording() async {
        guard let session else {
            phase = .idle
            return
        }
        self.session = nil
        // Same ordering requirement as `stopRecording()` above — detach the preview layer
        // before awaiting the session's own teardown.
        cameraPreviewPresenter?(nil)
        await session.cancel()
        lastErrorKind = nil
        phase = .idle
    }

    private func projectFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone.current
        return "\(formatter.string(from: now())).qreataproj"
    }

    /// Sets `lastErrorKind` and `phase` together so they can never disagree about whether
    /// the current `.error` is a screen-recording permission problem.
    private func fail(with error: Error) {
        lastErrorKind = errorKind(for: error)
        phase = .error(errorMessage(for: error))
    }

    /// Only the screen-permission case is classified as `.permission` — a denied camera/mic
    /// permission still lands in `.error`, but doesn't offer the "Открыть настройки →
    /// Запись экрана" shortcut, which would be misleading for those.
    private func errorKind(for error: Error) -> RecordingErrorKind {
        guard let recordingError = error as? RecordingError,
              case .permissionDenied("screen") = recordingError else {
            return .other
        }
        return .permission
    }

    private func errorMessage(for error: Error) -> String {
        guard let recordingError = error as? RecordingError else {
            return "Не удалось начать запись: \(error.localizedDescription)"
        }
        switch recordingError {
        case .permissionDenied("screen"):
            return "Нет разрешения на запись экрана. Включите Qreata в Настройках → Конфиденциальность → Запись экрана и перезапустите приложение."
        case .permissionDenied(let what):
            return "Нет разрешения на запись. Проверьте настройки конфиденциальности. (\(what))"
        case .deviceUnavailable(let what):
            return "Устройство недоступно: \(what)."
        case .writerFailed(let what):
            return "Ошибка записи: \(what)."
        }
    }
}
