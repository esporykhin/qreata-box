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

    /// Shows/hides the floating camera preview bubble. Called with the live capture
    /// session on record start (when `cameraEnabled`) and with `nil` on stop/cancel.
    /// Injected rather than called directly so the view model stays testable without
    /// AppKit; `QreataApp` wires the real panel-presenting implementation.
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
            phase = .recording(started: now())
            if cameraEnabled {
                cameraPreviewPresenter?(handle.cameraPreviewSession)
            }
        } catch {
            session = nil
            phase = .error(errorMessage(for: error))
        }
    }

    /// Stops the active session and returns the finished project's URL. Returns `nil`
    /// (without touching `phase`/`lastProjectURL`) if nothing was recording.
    public func stopRecording() async -> URL? {
        guard let session else { return nil }
        self.session = nil
        cameraPreviewPresenter?(nil)
        do {
            let url = try await session.stop()
            lastProjectURL = url
            phase = .idle
            return url
        } catch {
            phase = .error(errorMessage(for: error))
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
        cameraPreviewPresenter?(nil)
        await session.cancel()
        phase = .idle
    }

    private func projectFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone.current
        return "\(formatter.string(from: now())).qreataproj"
    }

    private func errorMessage(for error: Error) -> String {
        guard let recordingError = error as? RecordingError else {
            return "Не удалось начать запись: \(error.localizedDescription)"
        }
        switch recordingError {
        case .permissionDenied:
            return "Нет разрешения на запись. Проверьте настройки конфиденциальности."
        case .deviceUnavailable:
            return "Устройство записи недоступно."
        case .writerFailed:
            return "Не удалось сохранить запись."
        }
    }
}
