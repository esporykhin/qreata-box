import AVFoundation
import CoreGraphics
import EditModel
import Foundation
import QuartzCore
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
    /// Opens a pause on the underlying `RecordingSession` (all tracks). No-op if already
    /// paused or nothing is recording.
    func pause() async
    /// Closes the currently-open pause and resumes every track. No-op if not paused.
    func resume() async
    /// Mirrors the underlying `RecordingSession.isPaused`.
    var isPaused: Bool { get }
    /// Updates the camera bubble's virtual-background effect while a recording is in
    /// progress — the live bubble's background-switcher control (see
    /// `CameraPreviewWindowController`'s hover pill, wired through
    /// `RecorderViewModel.setCameraBackground(_:)`) calls this so the recorded project's
    /// initial `cameraLayer.background`, written at `stop()`, carries whatever the user
    /// last picked instead of only what was chosen before `start()`. Default no-op (see
    /// the extension below) — only `SessionHandleLive` overrides it; fakes in tests don't
    /// need to simulate it.
    func updateCameraBackground(_ effect: CameraBackgroundEffect?)
    func updatePrivacyRegions(_ regions: [PrivacyRegion]) async
    func setElementPrivacyProvider(_ provider: ScreenElementPrivacyProviding) async
    func setAnnotationProvider(_ provider: ScreenAnnotationProviding) async
    /// Set after `stop()` returns when the recording finished with a non-fatal warning
    /// (some usable media, but not every track completed cleanly — see
    /// `RecordingSession.lastStopWarning`'s doc comment). `nil` after a clean stop. Default
    /// (below) is `nil` — only `SessionHandleLive` overrides it; fakes in tests don't need
    /// to simulate it unless a test specifically exercises the warning path.
    var lastRecordingWarning: String? { get }
    /// Called at most once per health ticker (500 ms in the live handle).  Fakes use the
    /// default no-op; keeping the callback at the session boundary avoids exposing recorder
    /// queues to SwiftUI.
    func setHealthSnapshotHandler(_ handler: @escaping (CaptureHealthSnapshot) -> Void)
}

public extension SessionHandle {
    func updateCameraBackground(_ effect: CameraBackgroundEffect?) {}
    func updatePrivacyRegions(_ regions: [PrivacyRegion]) async {}
    func setElementPrivacyProvider(_ provider: ScreenElementPrivacyProviding) async {}
    func setAnnotationProvider(_ provider: ScreenAnnotationProviding) async {}
    var lastRecordingWarning: String? { nil }
    func setHealthSnapshotHandler(_ handler: @escaping (CaptureHealthSnapshot) -> Void) {}
}

/// Which of the launcher panel's three inline-accordion settings sections (if any) is
/// currently expanded. Lives on `RecorderViewModel` — not as private `@State` inside
/// `LauncherIdleView` — specifically so `LauncherView`'s existing
/// `viewModel.objectWillChange` subscription (see that type's doc comment) picks up
/// expand/collapse the same way it already picks up every other layout-affecting recorder
/// property change, and re-measures/resizes the panel to fit.
public enum LauncherSettingsSection: Equatable {
    case screen
    case camera
    case microphone
    case background
}

/// Drives the menu-bar recording flow: owns the current phase and recording options,
/// and delegates the actual capture work to an injected `SessionHandle`.
@MainActor
public final class RecorderViewModel: ObservableObject {
    public struct ReplaceTakePreparation: Equatable {
        public let projectURL: URL
        public let sourceRange: TimeRange
        public let videoOnly: Bool

        public init(projectURL: URL, sourceRange: TimeRange, videoOnly: Bool = false) {
            self.projectURL = projectURL
            self.sourceRange = sourceRange
            self.videoOnly = videoOnly
        }
    }
    @Published public var phase: RecorderPhase = .idle
    @Published public var preset: QualityPreset = .p1080
    @Published public var recordingMode: RecordingMode = .screen {
        didSet {
            if recordingMode == .cameraOnly {
                cameraEnabled = true
                // A 4K canvas cannot add detail the selected webcam never captured. On
                // current Mac/Continuity devices it only magnifies noise and wastes export
                // bitrate, so camera-only tops out at an honest 1080p canvas.
                if preset == .p4k { preset = .p1080 }
            }
            invalidateActivePreflightApproval()
        }
    }
    @Published public var cameraCanvasFormat: CameraCanvasFormat = .portrait {
        didSet { invalidateActivePreflightApproval() }
    }
    @Published public var cameraEnabled = true
    /// Controls only the launcher's live self-preview. It is intentionally independent
    /// from `cameraEnabled`: enabling camera *recording* must not open the physical camera
    /// while the launcher is idle. The preview is an explicit, temporary opt-in and is
    /// cleared when a recording starts, stops, or is cancelled.
    @Published public var cameraPreviewEnabled = false
    @Published public var micEnabled = true
    @Published public var selectedCameraID: String?
    @Published public var selectedMicID: String?
    /// Virtual-background effect for the camera bubble, chosen in `LauncherIdleView`
    /// before recording starts. `nil` (the default) means the raw camera feed. Read by
    /// `startRecording()` when building the session's `RecordingConfiguration` (drives the
    /// live bubble compositor and the recorded project's initial `cameraLayer.background`
    /// — see that struct's doc comment) and by `CameraPreviewWindowController` at
    /// show-time. `LauncherIdleView`'s color/blur/none picker now writes through
    /// `setCameraBackground(_:)` below (logs the change) instead of assigning this directly.
    @Published public var cameraBackground: CameraBackgroundEffect?
    /// Which launcher settings section is expanded, if any — see `LauncherSettingsSection`'s
    /// doc comment for why this lives here instead of local view state.
    @Published public var expandedLauncherSection: LauncherSettingsSection?
    /// Whether the recorded project should start with its cursor overlay enabled —
    /// plumbed the same way as `cameraBackground` (read by `startRecording()` into
    /// `RecordingConfiguration.cursorEnabled`, which `SessionHandleLive` seeds
    /// `edit.json`'s initial `cursorLayer` from). Default `true`, matching
    /// `CursorLayerLogic.effective(nil)`'s own "shown by default" contract.
    @Published public var cursorEnabled: Bool = true
    /// The self-view/bubble's shape — круг/квадрат/прямоугольник, chosen in the launcher
    /// (`TellaLauncherView`'s Вид chip row). Drives the recording-time camera bubble and,
    /// via `LauncherSelfViewShape.cameraShape`, seeds the recorded project's initial
    /// `EditState.cameraLayer.shape`. Persisted across launches (`UserDefaults`) via
    /// `didSet`, same pattern as `launcherSize` below.
    @Published public var launcherShape: LauncherSelfViewShape = RecorderViewModel.loadLauncherShape() {
        didSet { UserDefaults.standard.set(launcherShape.rawValue, forKey: Self.launcherShapeDefaultsKey) }
    }
    /// The self-view/bubble's size — S/M/L, chosen alongside `launcherShape`. See that
    /// property's doc comment.
    @Published public var launcherSize: LauncherSelfViewSize = RecorderViewModel.loadLauncherSize() {
        didSet { UserDefaults.standard.set(launcherSize.rawValue, forKey: Self.launcherSizeDefaultsKey) }
    }
    /// Exact source identity persisted through `AppSettings`. Unlike the old display ID,
    /// it can represent a window, an application, or an area without lossy conversions.
    @Published public var captureTarget: CaptureTarget? {
        didSet {
            settings.captureTarget = captureTarget
            if oldValue != captureTarget { privacyRegions = [] }
        }
    }
    private let elementPrivacyController = ElementPrivacyController()
    /// Drawing and fixed blur areas made while recording — see `RecordingToolsController`.
    let recordingTools = RecordingToolsController()
    @Published public var privateElementCount = 0
    private var choosingPrivacyElements = false

    public func choosePrivacyElements() {
        guard !choosingPrivacyElements, recordingMode == .screen else { return }
        choosingPrivacyElements = true
        recordingTools.deactivate()
        Task { @MainActor in
            let wasRecording: Bool
            if case .recording = phase { wasRecording = true } else { wasRecording = false }
            let resumeAfter = wasRecording && !isPaused
            if resumeAfter { await pauseRecording() }
            elementPrivacyController.begin(onCountChanged: { [weak self] count in self?.privateElementCount = count },
                onDone: { [weak self] in
                    guard let self else { return }
                    self.choosingPrivacyElements = false
                    if resumeAfter, case .recording = self.phase { Task { await self.resumeRecording() } }
                })
        }
    }

    @Published public var privacyRegions: [PrivacyRegion] = []
    @Published public var capturePrivacyPolicy: CapturePrivacyPolicy {
        didSet { settings.capturePrivacyPolicy = capturePrivacyPolicy }
    }
    /// Compatibility convenience for display-only callers. Setting it makes the choice
    /// explicit; a missing explicit display consequently fails instead of falling back.
    @Published public var selectedDisplayID: CGDirectDisplayID? {
        didSet {
            guard let selectedDisplayID else { return }
            captureTarget = .display(CaptureDisplayTarget(displayID: selectedDisplayID))
        }
    }
    @Published public private(set) var lastProjectURL: URL?
    /// Non-nil while the record screen was opened from an existing editor via
    /// "Add clip". Capture still writes into a fresh crash-recoverable package; only a
    /// successfully finalized take is merged into this project by `stopRecording()`.
    @Published public private(set) var appendTargetProjectURL: URL?
    /// Non-nil when the next temporary recording must replace a selected source interval
    /// in an existing project instead of becoming a standalone project or appended clip.
    @Published public private(set) var replaceTakePreparation: ReplaceTakePreparation?
    private var preflightApprovalCache = RecordingPreflightApprovalCache()
    /// Set alongside `phase = .error(...)`; `nil` whenever `phase` isn't `.error`.
    @Published public private(set) var lastErrorKind: RecordingErrorKind?
    /// Set after a successful `stopRecording()` when the recording finished with a non-fatal
    /// warning — e.g. the real incident this fixes, where ScreenCaptureKit's stream died at
    /// ~380s into a 15.6-minute recording but camera+mic ran the full length. The recording
    /// still opens in the editor (`phase` goes to `.idle`, not `.error`) — this is purely
    /// informational, for a UI banner/toast to show alongside it. Cleared at the start of
    /// every new recording and on a clean stop.
    @Published public private(set) var lastRecordingWarning: String?
    /// Mirrors the active session's pause state; always `false` outside `.recording`.
    @Published public private(set) var isPaused = false
    /// Current recording-health state, updated by the live session every 500 ms. `nil`
    /// outside recording so stale warnings never leak into the next take.
    @Published public private(set) var captureHealth: CaptureHealthSnapshot?
    /// Deduplicates the emergency stop requested by repeated low-disk health ticks.
    private var lowDiskStopInProgress = false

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

    /// Shows/hides a standalone floating controls pill for the "camera OFF" case, where
    /// there's no video to bubble but the same pause/stop/cancel controls should still
    /// float above every window. Called on every start/stop/cancel regardless of
    /// `cameraEnabled` — it's up to whoever wires this (`QreataApp`, via
    /// `CameraPreviewWindowController.presentHUD`) to skip showing it when the camera
    /// bubble (with its own hover pill) is already up, so the two don't stack.
    public var recordingHUDPresenter: ((Bool) -> Void)?

    /// Feeds live BGRA camera frames (from `CameraTrackRecorderLive.previewFrameHandler`,
    /// via `SessionHandleLive`) onward. Injected the same way as
    /// `cameraPreviewPresenter`/`recordingHUDPresenter` — `AppDelegate` wires this to
    /// broadcast through its `Multicast<CVPixelBuffer>` (feeding the floating bubble's
    /// effect compositor) and hands the SAME closure through to `SessionHandleLive`'s
    /// initializer.
    public var cameraFrameSink: ((CVPixelBuffer) -> Void)?

    /// Lets AppKit-side controls (the camera bubble's hover pill, the camera-off HUD
    /// pill) trigger the same "stop, then open the finished project" flow the menu bar's
    /// "Стоп" button does, without those controllers needing their own `openWindow`
    /// environment access. Wired by `LauncherView` (which already has `openWindow`) on
    /// appear.
    /// Called only after the capture session successfully finalizes its project.
    public var onRecordingCompleted: (() -> Void)?
    public var openEditorAfterStop: ((URL) -> Void)?

    /// Awaited right before `sessionFactory` is called, at the start of every recording —
    /// lets a caller hand off a resource to the real recording before it starts competing
    /// for it. Concretely: `LauncherView` wires this to `SelfPreviewController
    /// .releaseForRecording()`, which relinquishes the launcher panel's claim on the
    /// shared `CameraSessionHubLive` camera session WITHOUT stopping it — the session
    /// stays warm/running so `CameraTrackRecorderLive` picks it straight back up instead
    /// of paying full device negotiation again from cold (previously this was a full,
    /// awaited `SelfPreviewController.stop()` — tearing the camera all the way down only
    /// to reopen it a moment later, a confirmed multi-second chunk of "Записать" latency).
    /// `nil` (tests, and any caller with nothing to hand off) is a no-op.
    public var preRecordingHandoff: (() async -> Void)?

    /// Rollback paired with `preRecordingHandoff`. A warm preview session is intentionally
    /// kept alive during the handoff so camera recording can start quickly; if building or
    /// starting the recording then fails, this hook must release it rather than leaving the
    /// privacy indicator on in an idle launcher. `LauncherView` wires it to
    /// `SelfPreviewController.stop()`.
    public var preRecordingRollback: (() async -> Void)?

    private let sessionFactory: (RecordingConfiguration) throws -> SessionHandle
    private let appendProject: (URL, URL) async throws -> URL
    private let replaceProject: (URL, URL, TimeRange) async throws -> URL
    private let replacementSleep: (UInt64) async throws -> Void
    private let settings: AppSettings
    /// Where the NEXT recording will land. Settable so the settings window can repoint it
    /// after the user picks a new "Папка записей" — `AppDelegate` is the only writer, and
    /// only from that settings sheet. Never mutate this while `phase == .recording`:
    /// `startRecording()` reads it once, at the start of a NEW recording, so a change here
    /// mid-recording has no effect on the recording already in flight but would confuse a
    /// *second*, concurrently-prepared one — same reentrancy boundary `startRecording()`
    /// already guards with its `.preparing`/`.recording` early return.
    public var projectDirectory: URL
    private let now: () -> Date
    private var session: SessionHandle?
    private var replacementAutoStopTask: Task<Void, Never>?

    private static let launcherShapeDefaultsKey = "launcherSelfViewShape"
    private static let launcherSizeDefaultsKey = "launcherSelfViewSize"

    private static func loadLauncherShape() -> LauncherSelfViewShape {
        UserDefaults.standard.string(forKey: launcherShapeDefaultsKey)
            .flatMap(LauncherSelfViewShape.init(rawValue:)) ?? .rectangle
    }

    private static func loadLauncherSize() -> LauncherSelfViewSize {
        UserDefaults.standard.string(forKey: launcherSizeDefaultsKey)
            .flatMap(LauncherSelfViewSize.init(rawValue:)) ?? .medium
    }

    /// Default location for recorded projects: `~/Movies/Qreata`. Overridable so tests
    /// never touch the real filesystem outside a temp directory.
    public nonisolated static var defaultProjectDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Movies")
            .appendingPathComponent("Qreata")
    }

    /// Where THIS view model's recordings actually land — `defaultProjectDirectory` unless
    /// overridden at init (tests point it at a temp directory). Read by the launcher's "Мои
    /// записи" list (`RecordingsLibrary.entries(in:)`) so it scans the same place recordings
    /// are actually written, not a hardcoded `~/Movies/Qreata`.
    public var projectsDirectory: URL { projectDirectory }

    public init(sessionFactory: @escaping (RecordingConfiguration) throws -> SessionHandle,
                projectDirectory: URL = RecorderViewModel.defaultProjectDirectory,
                settings: AppSettings = AppSettings(),
                appendProject: @escaping (URL, URL) async throws -> URL = { source, target in
                    let appended = try await ProjectClipAppender().appendDetails(sourceProjectURL: source,
                                                                                   to: target)
                    // Opening the editor must not wait for a potentially cold Whisper
                    // model. Media is already committed; speech post-processing continues
                    // in the background and tells the open script panel to reload on disk.
                    Task {
                        do {
                            let merged = try await AppendedClipTranscription().transcribeAndMerge(appended)
                            FileLog.log("RecorderViewModel.appendTranscript: merged=\(merged) target=\(target.path)")
                            if merged {
                                NotificationCenter.default.post(name: .qreataTranscriptDidChange,
                                                                object: appended.projectURL)
                            }
                        } catch {
                            // A failed optional speech pass must never turn a successful
                            // Add Clip into an apparent recording loss.
                            FileLog.log("RecorderViewModel.appendTranscript: deferred after failure: \(error)")
                        }
                    }
                    return appended.projectURL
                },
                replaceProject: @escaping (URL, URL, TimeRange) async throws -> URL = { source, target, range in
                    let replaced = try await ProjectTakeReplacer().replaceDetails(
                        sourceProjectURL: source, to: target, replacingSessionRange: range)
                    Task {
                        do {
                            let merged = try await AppendedClipTranscription().transcribeAndMerge(replaced.appendedClip)
                            FileLog.log("RecorderViewModel.replaceTranscript: merged=\(merged) target=\(target.path)")
                            if merged {
                                NotificationCenter.default.post(name: .qreataTranscriptDidChange,
                                                                object: replaced.appendedClip.projectURL)
                            }
                        } catch {
                            FileLog.log("RecorderViewModel.replaceTranscript: deferred after failure: \(error)")
                        }
                    }
                    return replaced.appendedClip.projectURL
                },
                replacementSleep: @escaping (UInt64) async throws -> Void = { nanoseconds in
                    try await Task.sleep(nanoseconds: nanoseconds)
                },
                now: @escaping () -> Date = Date.init) {
        self.sessionFactory = sessionFactory
        self.appendProject = appendProject
        self.replaceProject = replaceProject
        self.replacementSleep = replacementSleep
        self.projectDirectory = projectDirectory
        self.settings = settings
        let storedCaptureTarget = settings.captureTarget
        self.captureTarget = storedCaptureTarget
        self.capturePrivacyPolicy = settings.capturePrivacyPolicy
        if case let .display(target) = storedCaptureTarget {
            self.selectedDisplayID = target.displayID
        } else {
            self.selectedDisplayID = nil
        }
        self.now = now
    }

    /// Arms the next recording as an additional clip in `projectURL`. It is deliberately
    /// preparation-only: the user still sees the normal source/device/preflight screen.
    public func prepareToAppendClip(to projectURL: URL) {
        guard case .idle = phase else { return }
        replaceTakePreparation = nil
        appendTargetProjectURL = projectURL
        FileLog.log("RecorderViewModel.prepareToAppendClip: target=\(projectURL.path)")
    }

    public func prepareToReplaceTake(in projectURL: URL, sourceRange: TimeRange, videoOnly: Bool = false) {
        guard case .idle = phase,
              sourceRange.start.isFinite, sourceRange.end.isFinite,
              sourceRange.end - sourceRange.start >= Timeline.minSegmentLength else { return }
        appendTargetProjectURL = nil
        replaceTakePreparation = ReplaceTakePreparation(projectURL: projectURL, sourceRange: sourceRange, videoOnly: videoOnly)
        FileLog.log("RecorderViewModel.prepareToReplaceTake: target=\(projectURL.path) range=\(sourceRange.start)...\(sourceRange.end)")
    }

    public var preparedEditorProjectURL: URL? {
        replaceTakePreparation?.projectURL ?? appendTargetProjectURL
    }

    /// Cancels the editor-to-recorder handoff before capture starts.
    public func cancelAppendPreparation() {
        guard session == nil else { return }
        if let appendTargetProjectURL {
            FileLog.log("RecorderViewModel.cancelAppendPreparation: target=\(appendTargetProjectURL.path)")
        }
        if let replacement = replaceTakePreparation {
            FileLog.log("RecorderViewModel.cancelReplacePreparation: target=\(replacement.projectURL.path)")
        }
        appendTargetProjectURL = nil
        replaceTakePreparation = nil
    }

    public func hasFreshActivePreflightApproval(now: Date = Date()) -> Bool {
        preflightApprovalCache.isFresh(for: currentPreflightFingerprint, now: now)
    }

    public func rememberActivePreflightApproval(now: Date = Date()) {
        preflightApprovalCache.approve(currentPreflightFingerprint, at: now)
    }

    public func invalidateActivePreflightApproval() {
        preflightApprovalCache.invalidate()
    }

    private var currentPreflightFingerprint: RecordingPreflightFingerprint {
        RecordingPreflightFingerprint(configuration: currentRecordingConfiguration,
                                      cameraID: selectedCameraID,
                                      microphoneID: selectedMicID)
    }

    /// Creates `~/Movies/Qreata/<yyyyMMdd-HHmmss>.qreataproj`, starts the session, and
    /// moves to `.recording`. Any failure (directory creation, session factory, or the
    /// session's own `start`) lands in `.error` with a Russian message instead of throwing.
    /// Reads `projectDirectory` exactly once, into a local, at the top of this method —
    /// `await preRecordingHandoff?()` below yields back to the run loop mid-call, and a
    /// settings-driven write to `projectDirectory` landing in that window must not let the
    /// directory `createDirectory` creates diverge from the one `projectURL` is built under.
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
        captureHealth = nil
        lowDiskStopInProgress = false
        // Recording is allowed to take over the camera, but the idle preview is not. In
        // particular, do not let the preview restart when this recording returns to idle.
        cameraPreviewEnabled = false
        // Total "Записать"-to-live latency (perf fix target: < 1.5s with camera+mic on —
        // see `CameraSessionHubLive`'s doc comment for the warm-start fix this measures).
        let clickedAt = CACurrentMediaTime()
        let configuration = currentRecordingConfiguration
        let projectDirectory = self.projectDirectory
        do {
            try FileManager.default.createDirectory(at: projectDirectory,
                                                     withIntermediateDirectories: true)
            // Must fully complete before `sessionFactory` — see `preRecordingHandoff`'s
            // doc comment for the device-contention bug this ordering fixes.
            await preRecordingHandoff?()
            let handle = try sessionFactory(configuration)
            await handle.setElementPrivacyProvider(elementPrivacyController.tracker)
            recordingTools.onWindowsChanged = { [weak self] windows in
                self?.elementPrivacyController.externalIgnoredWindows = windows
            }
            await handle.setAnnotationProvider(recordingTools.store)
            recordingTools.probeElement = { [weak self] point, completion in
                guard let self else { completion(nil); return }
                self.elementPrivacyController.probe(at: point, completion: completion)
            }
            recordingTools.toggleElement = { [weak self] point in
                guard let self else { return }
                guard self.elementPrivacyController.hasAccess else {
                    // The alert is an ordinary window: it would sit under the drawing overlay.
                    self.recordingTools.deactivate()
                    self.elementPrivacyController.presentAccessAlert()
                    return
                }
                self.elementPrivacyController.toggle(at: point) { [weak self] count in
                    guard let self else { return }
                    if let count {
                        self.privateElementCount = count
                        self.recordingTools.elementCount = count
                    } else {
                        self.recordingTools.showNotice(QreataL10n.tr("tools.elementNotFound"))
                    }
                }
            }
            recordingTools.clearElements = { [weak self] in
                self?.elementPrivacyController.clearSelection()
                self?.privateElementCount = 0
            }
            if recordingMode == .screen { recordingTools.beginSession() }
            let projectURL = projectDirectory.appendingPathComponent(projectFileName())
            // The live handle resolves the real capture dimensions itself (it needs
            // `DisplayInfo`, an async system call the view model must not depend on to stay
            // testable); this placeholder only exists to satisfy the protocol shape.
            try await handle.start(projectURL: projectURL, dimensions: Dimensions(width: 0, height: 0))
            handle.setHealthSnapshotHandler { [weak self, weak handle] snapshot in
                guard let self else { return }
                self.captureHealth = snapshot
                guard let handle, self.session === handle, !self.lowDiskStopInProgress,
                      snapshot.disk.status == .warning || snapshot.disk.status == .critical else { return }
                self.lowDiskStopInProgress = true
                FileLog.log("RecorderViewModel: low disk detected during recording; stopping safely")
                Task { @MainActor [weak self, weak handle] in
                    guard let self, let handle, self.session === handle else { return }
                    if let url = await self.stopRecording() {
                        self.lastRecordingWarning = QreataL10n.tr("recording.lowDiskAutoStopped")
                        self.openEditorAfterStop?(url)
                    }
                }
            }
            session = handle
            lastErrorKind = nil
            lastRecordingWarning = nil
            captureHealth = nil
            isPaused = false
            phase = .recording(started: now())
            recordingHUDPresenter?(true)
            armReplacementAutoStopIfNeeded()
            let totalMillis = (CACurrentMediaTime() - clickedAt) * 1000
            FileLog.log(String(format: "RecorderViewModel.startRecording: \"Записать\" to live session in %.0fms", totalMillis))
            // Deliberately NOT calling `cameraPreviewPresenter?(handle.cameraPreviewSession)`
            // here anymore — see `cameraPreviewPresenter`'s doc comment for why. Showing the
            // bubble is now `SessionHandleLive`'s responsibility, from inside `start()`
            // (before `handle.start(...)` above even returns), so it isn't shown twice
            // (which would itself retrigger the graph-reconfiguration bug this fixes) or
            // shown too late.
        } catch {
            session = nil
            invalidateActivePreflightApproval()
            await preRecordingRollback?()
            fail(with: error)
        }
    }

    /// Single source of truth shared by preflight and the real session start. Keeping this
    /// public/read-only prevents the UI from validating one set of toggles and recording a
    /// subtly different configuration a moment later.
    public func setRecordingPrivacyRegions(_ regions: [PrivacyRegion]) async {
        await session?.updatePrivacyRegions(regions)
        privacyRegions = regions
    }

    public var currentRecordingConfiguration: RecordingConfiguration {
        RecordingConfiguration(preset: preset, fps: 30,
                               mode: recordingMode,
                               cameraCanvasFormat: cameraCanvasFormat,
                               captureCamera: recordingMode == .cameraOnly ? true : cameraEnabled,
                               captureMic: micEnabled,
                               cameraBackground: recordingMode == .screen && cameraEnabled ? cameraBackground : nil,
                               cursorEnabled: recordingMode == .screen && cursorEnabled,
                               cameraShape: launcherShape.cameraShape,
                               captureTarget: captureTarget,
                               capturePrivacyPolicy: capturePrivacyPolicy,
                               privacyRegions: privacyRegions.isEmpty ? nil : privacyRegions)
    }

    /// Stops the active session and returns the finished project's URL. Returns `nil`
    /// (without touching `phase`/`lastProjectURL`) if nothing was recording.
    public func stopRecording() async -> URL? {
        elementPrivacyController.cancelForSessionEnd(); choosingPrivacyElements = false
        recordingTools.endSession()
        cancelReplacementAutoStop()
        guard let session else { return nil }
        self.session = nil
        lowDiskStopInProgress = false
        captureHealth = nil
        cameraPreviewEnabled = false
        // IMPORTANT: must run before `session.stop()` below, not after. The preview bubble's
        // `AVCaptureVideoPreviewLayer` shares the camera's `AVCaptureSession`; hiding it here
        // detaches the layer from that session (see `CameraPreviewWindowController.hide()`)
        // before the camera track's own `stop()` runs, to rule out the preview layer keeping
        // the session's capture graph busy during a stop-hang repro.
        cameraPreviewPresenter?(nil)
        recordingHUDPresenter?(false)
        do {
            let capturedURL = try await session.stop()
            onRecordingCompleted?()
            let url: URL
            if let replacement = replaceTakePreparation {
                FileLog.log("RecorderViewModel.stopRecording: replacing source=\(capturedURL.path) target=\(replacement.projectURL.path)")
                do {
                    if replacement.videoOnly {
                        url = try await ProjectTakeReplacer().replaceVideoOnly(sourceProjectURL: capturedURL,
                            to: replacement.projectURL, range: replacement.sourceRange)
                    } else {
                        url = try await replaceProject(capturedURL, replacement.projectURL, replacement.sourceRange)
                    }
                    FileLog.log("RecorderViewModel.stopRecording: replacement succeeded target=\(url.path)")
                } catch {
                    replaceTakePreparation = nil
                    lastProjectURL = capturedURL
                    lastErrorKind = nil
                    lastRecordingWarning = QreataL10n.tr("recording.replaceFailedSavedSeparately")
                    isPaused = false
                    phase = .idle
                    FileLog.log("RecorderViewModel.stopRecording: replacement failed, preserved standalone take: \(error)")
                    return capturedURL
                }
            } else if let target = appendTargetProjectURL {
                FileLog.log("RecorderViewModel.stopRecording: appending source=\(capturedURL.path) target=\(target.path)")
                do {
                    url = try await appendProject(capturedURL, target)
                    FileLog.log("RecorderViewModel.stopRecording: append succeeded target=\(url.path)")
                } catch {
                    // Never discard a successfully finalized take merely because the
                    // merge failed. Open it as a standalone project and tell the user
                    // exactly what happened; the original project remains untouched.
                    appendTargetProjectURL = nil
                    lastProjectURL = capturedURL
                    lastErrorKind = nil
                    lastRecordingWarning = QreataL10n.tr("recording.appendFailedSavedSeparately")
                    isPaused = false
                    phase = .idle
                    FileLog.log("RecorderViewModel.stopRecording: append failed, preserved standalone take: \(error)")
                    return capturedURL
                }
            } else {
                url = capturedURL
            }
            appendTargetProjectURL = nil
            replaceTakePreparation = nil
            lastProjectURL = url
            lastErrorKind = nil
            lastRecordingWarning = session.lastRecordingWarning
            if let lastRecordingWarning {
                FileLog.log("RecorderViewModel.stopRecording: finished with warning: \(lastRecordingWarning)")
            }
            isPaused = false
            phase = .idle
            return url
        } catch {
            fail(with: error)
            return nil
        }
    }

    /// Discards the active session without producing a project.
    public func cancelRecording() async {
        elementPrivacyController.cancelForSessionEnd(); choosingPrivacyElements = false
        recordingTools.endSession()
        cancelReplacementAutoStop()
        guard let session else {
            cameraPreviewEnabled = false
            appendTargetProjectURL = nil
            replaceTakePreparation = nil
            phase = .idle
            return
        }
        self.session = nil
        lowDiskStopInProgress = false
        captureHealth = nil
        cameraPreviewEnabled = false
        // Same ordering requirement as `stopRecording()` above — detach the preview layer
        // before awaiting the session's own teardown.
        cameraPreviewPresenter?(nil)
        recordingHUDPresenter?(false)
        await session.cancel()
        appendTargetProjectURL = nil
        replaceTakePreparation = nil
        lastErrorKind = nil
        lastRecordingWarning = nil
        isPaused = false
        phase = .idle
    }

    /// Opens a pause on the active session. A no-op outside `.recording` (including while
    /// `.preparing`, where there's no session yet) or when already paused.
    public func pauseRecording() async {
        guard case .recording = phase, let session else { return }
        await session.pause()
        isPaused = session.isPaused
    }

    /// Closes the currently-open pause. A no-op outside `.recording` or when not paused.
    public func resumeRecording() async {
        guard case .recording = phase, let session else { return }
        await session.resume()
        isPaused = session.isPaused
    }

    /// Finalizes the current take and immediately starts a fresh one with the same
    /// settings. Restart must never call `cancel()`: the previous take remains available
    /// if the new attempt fails or the app crashes. With no active session this simply
    /// starts a recording.
    public func restartRecording() async {
        // A Replace Take recording is intentionally different: its in-progress package is
        // only a temporary attempt at the selected range. Restart means "discard this
        // attempt and try the same replacement again", never silently commit a partial
        // take into the editor. `cancelRecording()` clears handoff state by design, so keep
        // the immutable preparation and re-arm it immediately before starting fresh.
        if session != nil, let replacement = replaceTakePreparation {
            await cancelRecording()
            replaceTakePreparation = replacement
            await startRecording()
            return
        }
        if session != nil, await stopRecording() == nil { return }
        await startRecording()
    }

    /// Elapsed recording time (frozen while paused), sourced from the session's own clock
    /// rather than wall-clock math against `phase`'s `started: Date` — so timer views built
    /// on this keep reading correctly across a pause/resume instead of just counting up.
    public func currentElapsed() -> Double {
        session?.elapsed() ?? 0
    }

    /// Compact, localized, actionable health notice for the floating recorder controls.
    /// The underlying monitor already deduplicates transitions; this projection never
    /// invents another warning stream or exposes diagnostic English to the user.
    public var activeCaptureHealthMessage: String? {
        guard !isPaused else { return nil }
        guard let issue = captureHealth?.issues.first else { return nil }
        let trackName: String = switch issue.track {
        case .screen: QreataL10n.tr("capture.health.track.screen")
        case .camera: QreataL10n.tr("capture.health.track.camera")
        case .microphone: QreataL10n.tr("capture.health.track.microphone")
        case .systemAudio: QreataL10n.tr("capture.health.track.systemAudio")
        case nil: ""
        }
        switch issue.localizationKey {
        case "capture.disk.critical": return QreataL10n.tr("capture.health.disk.critical")
        case "capture.disk.warning": return QreataL10n.tr("capture.health.disk.warning")
        case "capture.track.stale": return QreataL10n.format("capture.health.track.stale", trackName)
        case "capture.track.disconnected": return QreataL10n.format("capture.health.track.disconnected", trackName)
        case "capture.track.failed": return QreataL10n.format("capture.health.track.failed", trackName)
        case "capture.track.drops.critical", "capture.track.drops.degraded":
            return QreataL10n.format("capture.health.track.drops", trackName)
        default: return QreataL10n.tr("capture.health.warning")
        }
    }

    /// Sets `cameraBackground` — used both before recording (`LauncherIdleView`'s in-app
    /// accordion picker) and, more importantly, DURING recording by the live bubble's
    /// background-switcher control (`CameraPreviewWindowController`'s hover pill). Setting
    /// the property alone is enough for the live compositor (`CameraPreviewWindowController`
    /// reads `cameraBackground` itself when the pill's control fires); forwarding to
    /// `session.updateCameraBackground` additionally is what makes the change land in the
    /// recorded project's `edit.json` at `stop()` instead of only whatever was chosen
    /// before `start()`.
    ///
    /// Logged unconditionally (`FileLog`, not just on failure) — the launcher's color swatch
    /// row used to appear to do nothing when it was rendered via a system `NSMenu`
    /// (`Image(systemName:).foregroundStyle(...)` doesn't tint inside `NSMenu` items, so
    /// every swatch showed as an identical black dot and it wasn't obvious from the UI alone
    /// whether a tap even registered). This line makes the next repro diagnosable without
    /// re-instrumenting the view: if a report like that recurs, the log confirms whether the
    /// view model ever saw the tap at all.
    public func setCameraBackground(_ effect: CameraBackgroundEffect?) {
        FileLog.log("RecorderViewModel.setCameraBackground: \(Self.describe(effect))")
        cameraBackground = effect
        session?.updateCameraBackground(effect)
    }

    private static func describe(_ effect: CameraBackgroundEffect?) -> String {
        switch effect {
        case .none: return "none"
        case .blur(let intensity): return "blur(\(intensity))"
        case .color(let hex): return "color(\(hex))"
        }
    }

    private func projectFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone.current
        let suffix = UUID().uuidString.prefix(8).lowercased()
        return "\(formatter.string(from: now()))-\(suffix).qreataproj"
    }

    /// Sets `lastErrorKind` and `phase` together so they can never disagree about whether
    /// the current `.error` is a screen-recording permission problem.
    private func fail(with error: Error) {
        cancelReplacementAutoStop()
        lastErrorKind = errorKind(for: error)
        phase = .error(errorMessage(for: error))
    }

    private func armReplacementAutoStopIfNeeded() {
        cancelReplacementAutoStop()
        guard let replacement = replaceTakePreparation else { return }
        let seconds = replacement.sourceRange.end - replacement.sourceRange.start
        let sleep = replacementSleep
        replacementAutoStopTask = Task { [weak self] in
            // Use the session clock rather than one wall-clock deadline. A paused take
            // must still contain the full selected duration; otherwise the core correctly
            // rejects it as too short and the user unexpectedly gets a standalone clip.
            while let self, !Task.isCancelled {
                let remaining = seconds - self.currentElapsed()
                guard remaining > 0 else { break }
                let nanoseconds = UInt64(min(max(remaining, 0.05) * 1_000_000_000,
                                             Double(UInt64.max)))
                do {
                    try await sleep(nanoseconds)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, let self else { return }
            if let projectURL = await self.stopRecording() {
                self.openEditorAfterStop?(projectURL)
            }
        }
    }

    private func cancelReplacementAutoStop() {
        replacementAutoStopTask?.cancel()
        replacementAutoStopTask = nil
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
        if let sourceError = error as? CaptureTargetError {
            return CaptureTargetErrorMessage.text(sourceError)
        }
        guard let recordingError = error as? RecordingError else {
            return QreataL10n.format("recording.startFailed", error.localizedDescription)
        }
        switch recordingError {
        case .captureTarget(let sourceError):
            return CaptureTargetErrorMessage.text(sourceError)
        case .permissionDenied("screen"):
            return QreataL10n.tr("recording.screenPermission")
        case .permissionDenied("accessibility"):
            return QreataL10n.tr("recording.accessibilityPermission")
        case .permissionDenied(let what):
            return QreataL10n.format("recording.permissionFailed", what)
        case .deviceUnavailable(let what):
            return QreataL10n.format("recording.deviceUnavailable", what)
        case .writerFailed(let what):
            return QreataL10n.format("recording.failed", what)
        case .diskSpace:
            return QreataL10n.tr("recording.insufficientDisk")
        }
    }
}
