import AVFoundation
import EditModel
import Foundation
import Recorder

/// Drives the `AVPlayer`s behind the editor preview: the screen recording (always
/// present, carries the system-audio track), an optional camera recording (muted —
/// its own audio isn't used), and an optional mic recording (audible, carries the
/// voice track). Not unit-tested — this is thin AVFoundation plumbing exercised by the
/// manual smoke test (Task 9); excluded from the coverage gate.
///
/// ## Timebase
/// `EditState` (segments, zoom regions, the playhead) is expressed in **session time**
/// — t=0 at `sessionStartHostTime`. Each recorded file's own t=0 is its own track's
/// start host time instead, which is almost never the same instant: tracks can start
/// capturing seconds apart (e.g. the screen track often starts before the camera/mic
/// tracks, or before the session is considered "started"). So a session time `t` lands
/// at file time `t + leadIn`, where `leadIn = sessionStartHostTime - trackStartHostTime`
/// is that track's head start. `leadIn` is 0 (no offset) whenever the manifest lacks the
/// anchors needed to compute it, preserving old behavior for projects recorded before
/// these anchors existed.
///
/// `leadIn` can be **negative**: the screen track's first-frame wait is best-effort (SCK
/// only delivers frames when screen content changes, and the cursor is excluded from
/// capture, so a static screen can legitimately produce no frames for the first several
/// seconds) — so `screenStartHostTime` is not guaranteed to land at or before
/// `sessionStartHostTime`. A negative `leadIn` correctly means "this track's content
/// begins after session zero" (there's real, played-back file content for `t < 0` in file
/// time that no session-time position maps to — everything from file t=0 up to `-leadIn`
/// is simply unreachable from the edited timeline, which is fine). Only the final
/// **file time** computed from a `leadIn` is clamped to `≥ 0` before seeking/observing —
/// never `leadIn` itself.
@MainActor
public final class PlayerController: ObservableObject {
    @Published public private(set) var isPlaying: Bool = false

    public let screenPlayer: AVPlayer
    public let cameraPlayer: AVPlayer?
    public let micPlayer: AVPlayer?
    /// Pixel-buffer tap on the camera player item, for the editor preview's real
    /// virtual-background rendering (`PreviewPlayerView.CameraBubbleEffectView`) — `nil`
    /// whenever there's no camera track. BGRA to match the live bubble compositor's
    /// (`CameraPreviewWindowController`) pixel format, so both paths feed the exact same
    /// `CameraEffectCompositor` code with no format conversion drift between them.
    public let cameraVideoOutput: AVPlayerItemVideoOutput?

    private let viewModel: EditorViewModel
    private let screenLeadIn: Double
    private let cameraLeadIn: Double
    private let micLeadIn: Double
    private var timeObserverToken: Any?
    /// Fires once a second while `isPlaying`, logging screen/camera rate + camera
    /// position — diagnostics for the camera-bubble-stays-static bug (see `play()`'s doc
    /// comment). Started in `play()`, stopped in `pause()`/`deinit`.
    private var diagnosticsTimer: Timer?

    /// How far (in seconds) the observed source time may drift from the edited timeline's
    /// expected source time before we treat it as "inside a cut" and seek past it.
    private static let segmentSkipTolerance: Double = 0.25

    /// How close to the end of the edited timeline counts as "reached the end" (pause).
    private static let endOfTimelineTolerance: Double = 0.05

    public init(viewModel: EditorViewModel, screenURL: URL, cameraURL: URL?, micURL: URL? = nil,
                screenStartHostTime: Double?, cameraStartHostTime: Double?,
                micStartHostTime: Double? = nil, sessionStartHostTime: Double? = nil) {
        self.viewModel = viewModel
        self.screenLeadIn = Self.leadIn(sessionStart: sessionStartHostTime, trackStart: screenStartHostTime)
        self.cameraLeadIn = Self.leadIn(sessionStart: sessionStartHostTime, trackStart: cameraStartHostTime)
        self.micLeadIn = Self.leadIn(sessionStart: sessionStartHostTime, trackStart: micStartHostTime)
        self.screenPlayer = AVPlayer(url: screenURL)

        if let cameraURL {
            let camera = AVPlayer(url: cameraURL)
            camera.isMuted = true
            // A known `AVPlayer` gotcha: with this left at its default (`true`), the
            // player can sit in `.waitingToPlayAtSpecifiedRate` (rate 0) indefinitely after
            // `.play()`/`.seek()` if it judges playback likely to stall — e.g. a shorter or
            // differently-encoded file than the one driving the UI's sense of "playing".
            // Diagnostics (`logCameraPlaybackState`) log `reasonForWaitingToPlay` to catch
            // this class of issue directly if it recurs.
            camera.automaticallyWaitsToMinimizeStalling = false
            self.cameraPlayer = camera

            // `AVPlayerItem.add(_:)` can be called immediately after the item is created —
            // it doesn't need to wait for `.status == .readyToPlay`; frames just aren't
            // available from `copyPixelBuffer(forItemTime:itemTimeForDisplay:)` until the
            // asset has actually loaded enough to produce one, which the effect compositor
            // (`PreviewPlayerView.EditorCameraBubbleCompositor`) already treats as "no frame
            // yet, skip this tick" rather than an error.
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            camera.currentItem?.add(output)
            self.cameraVideoOutput = output
        } else {
            self.cameraPlayer = nil
            self.cameraVideoOutput = nil
        }

        if let micURL {
            let mic = AVPlayer(url: micURL)
            mic.volume = 1.0
            mic.automaticallyWaitsToMinimizeStalling = false
            self.micPlayer = mic
        } else {
            self.micPlayer = nil
        }

        if let cameraURL {
            // Fire-and-forget: logs whether AVFoundation itself considers the recorded
            // camera file playable at all, without blocking this (synchronous) init.
            Task.detached(priority: .utility) {
                let asset = AVURLAsset(url: cameraURL)
                let playable = (try? await asset.load(.isPlayable)) ?? false
                FileLog.log("PlayerController.init: camera asset isPlayable=\(playable) url=\(cameraURL.lastPathComponent)")
            }
        }

        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserverToken = screenPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.handleTick(fileTime: time.seconds)
            }
        }
    }

    deinit {
        if let timeObserverToken {
            screenPlayer.removeTimeObserver(timeObserverToken)
        }
        diagnosticsTimer?.invalidate()
    }

    /// A track's head start relative to session zero: how much of its file plays out
    /// before the session (and thus the edited timeline) begins. Zero whenever either
    /// anchor is missing (older manifests). Can be **negative** when the track actually
    /// started capturing *after* session zero (see this type's doc comment) — do not clamp
    /// here; only the final file time derived from `leadIn` gets clamped, at the seek/sync
    /// call sites below.
    private static func leadIn(sessionStart: Double?, trackStart: Double?) -> Double {
        guard let sessionStart, let trackStart else { return 0 }
        return sessionStart - trackStart
    }

    // MARK: - Transport

    /// Diagnosed (ongoing) bug: the camera bubble renders a static frame while the screen
    /// keeps playing. A first pass fixed a known `AVPlayer` race — `syncCamera`/`syncMic`
    /// issue an exact (`toleranceBefore/After: .zero`) `seek(to:)`, asynchronous and slow
    /// to land, and calling `.play()` immediately afterward can race AVFoundation's
    /// internal "resume after seek" bookkeeping — by only calling play *after* the seek's
    /// completion handler fires (`seekThenPlay`). That alone did not resolve a live repro,
    /// so this pass adds: (1) `playImmediately(atRate:)` instead of `.play()` in that same
    /// completion handler — bypasses `automaticallyWaitsToMinimizeStalling`'s "wait until
    /// enough is buffered" logic entirely, which is the standard remedy for an `AVPlayer`
    /// stuck at `.timeControlStatus == .waitingToPlayAtSpecifiedRate` with `rate == 0`
    /// despite `.play()` having been called; (2) `automaticallyWaitsToMinimizeStalling =
    /// false` set on both `cameraPlayer`/`micPlayer` at construction (belt-and-suspenders
    /// with (1)); (3) verified (unchanged) that `handleTick`'s periodic sync only
    /// re-seeks camera/mic on an actual segment-skip, never on every regular tick during
    /// normal playback — confirmed not a contributing cause; (4) `FileLog` diagnostics
    /// (camera `rate`/`timeControlStatus`/`reasonForWaitingToPlay`/item status+error) at
    /// `play()` and once a second while playing, to pin down the exact stuck state on the
    /// next repro if this pass still doesn't fully resolve it.
    public func play() {
        logCameraPlaybackState(context: "play() begin")
        let sessionSource = screenPlayer.currentTime().seconds - screenLeadIn
        seekThenPlay(cameraPlayer, toSessionSource: sessionSource, leadIn: cameraLeadIn, label: "camera")
        seekThenPlay(micPlayer, toSessionSource: sessionSource, leadIn: micLeadIn, label: "mic")
        screenPlayer.play()
        isPlaying = true
        startDiagnosticsTimer()
    }

    /// Seeks `player` to `sessionSource + leadIn` (clamped to `≥ 0`, same formula as
    /// `syncCamera`/`syncMic`) and, once that seek's completion handler fires, calls
    /// `playImmediately(atRate: 1.0)` rather than `.play()` — see `play()`'s doc comment.
    /// The completion handler isn't guaranteed to run on the main actor, so it hops back
    /// explicitly before touching `player` again.
    private func seekThenPlay(_ player: AVPlayer?, toSessionSource sessionSource: Double,
                              leadIn: Double, label: String) {
        guard let player else { return }
        let fileTime = max(0, sessionSource + leadIn)
        let target = CMTime(seconds: fileTime, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor in
                player?.playImmediately(atRate: 1.0)
                FileLog.log("PlayerController.seekThenPlay: \(label) seek completion finished=\(finished), called playImmediately")
                if label == "camera" {
                    self?.logCameraPlaybackState(context: "seekThenPlay completion")
                }
            }
        }
    }

    public func pause() {
        screenPlayer.pause()
        cameraPlayer?.pause()
        micPlayer?.pause()
        isPlaying = false
        stopDiagnosticsTimer()
    }

    // MARK: - Diagnostics

    /// One-shot snapshot of the camera player's playback state — `rate`,
    /// `timeControlStatus`, `reasonForWaitingToPlay`, and the current item's `status`/
    /// `error`. `reasonForWaitingToPlay == .toMinimizeStalls` alongside `rate == 0` is the
    /// textbook signature of the exact stuck-after-play bug this file works around.
    private func logCameraPlaybackState(context: String) {
        guard let cameraPlayer else { return }
        let rate = cameraPlayer.rate
        let status = cameraPlayer.timeControlStatus
        let reason = cameraPlayer.reasonForWaitingToPlay?.rawValue ?? "nil"
        let itemStatus = cameraPlayer.currentItem?.status
        let itemError = cameraPlayer.currentItem?.error
        FileLog.log("""
            PlayerController.\(context): camera rate=\(rate) timeControlStatus=\(status.rawValue) \
            reasonForWaitingToPlay=\(reason) itemStatus=\(String(describing: itemStatus)) \
            itemError=\(String(describing: itemError))
            """)
    }

    private func startDiagnosticsTimer() {
        stopDiagnosticsTimer()
        diagnosticsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.logPeriodicDiagnostics()
            }
        }
    }

    private func stopDiagnosticsTimer() {
        diagnosticsTimer?.invalidate()
        diagnosticsTimer = nil
    }

    private func logPeriodicDiagnostics() {
        let screenRate = screenPlayer.rate
        let cameraRateText = cameraPlayer.map { String($0.rate) } ?? "nil"
        let cameraCurrentTimeText = cameraPlayer.map { String($0.currentTime().seconds) } ?? "nil"
        FileLog.log("""
            PlayerController.diagnostics: screenRate=\(screenRate) \
            cameraRate=\(cameraRateText) cameraCurrentTime=\(cameraCurrentTimeText)
            """)
    }

    public func seek(toEdited edited: Double) {
        let sourceTime = Timeline.sourceTime(forEdited: edited, in: viewModel.state.segments)
        seekScreen(toSessionSource: sourceTime)
        syncCamera(toSessionSource: sourceTime)
        syncMic(toSessionSource: sourceTime)
        viewModel.playheadEdited = edited
    }

    // MARK: - Tick handling

    private func handleTick(fileTime: Double) {
        guard fileTime.isFinite else { return }
        let sourceTime = fileTime - screenLeadIn
        let segments = viewModel.state.segments
        let editedTime = Timeline.editedTime(forSource: sourceTime, in: segments)
        viewModel.playheadEdited = editedTime

        // Segment skip: if the current source time has drifted from what the edited
        // timeline expects (e.g. playback is inside a cut segment), jump forward to the
        // source time the edited position actually maps to. This `if` is the ONLY place
        // `handleTick` (called ~30/s during playback) touches `syncCamera`/`syncMic` —
        // confirmed by inspection (not just intent) while diagnosing the
        // camera-stays-static bug: during ordinary playback with no drift, camera/mic are
        // left running on their own internal clock via `.play()`/`playImmediately(atRate:)`
        // in `play()`, never re-seeked here. Re-seeking every tick would itself be a
        // plausible cause of a camera that never visibly advances (endless seek-thrash),
        // so this was worth verifying explicitly rather than assuming.
        let expectedSource = Timeline.sourceTime(forEdited: editedTime, in: segments)
        if abs(sourceTime - expectedSource) > Self.segmentSkipTolerance {
            seekScreen(toSessionSource: expectedSource)
            syncCamera(toSessionSource: expectedSource)
            syncMic(toSessionSource: expectedSource)
        }

        if isPlaying, editedTime >= viewModel.editedDuration - Self.endOfTimelineTolerance {
            pause()
        }
    }

    // MARK: - Seeking helpers

    private func seekScreen(toSessionSource sessionSource: Double) {
        let fileTime = max(0, sessionSource + screenLeadIn)
        let target = CMTime(seconds: fileTime, preferredTimescale: 600)
        screenPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Positions the camera player so it stays in sync with the screen player, at the
    /// same session-time instant. Clamps the final file time (not `sessionSource` or
    /// `cameraLeadIn` individually) to `≥ 0` — `cameraLeadIn` may legitimately be negative.
    private func syncCamera(toSessionSource sessionSource: Double) {
        guard let cameraPlayer else { return }
        let fileTime = max(0, sessionSource + cameraLeadIn)
        let target = CMTime(seconds: fileTime, preferredTimescale: 600)
        cameraPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Positions the mic player so it stays in sync with the screen player, at the same
    /// session-time instant. Clamps the final file time (not `sessionSource` or
    /// `micLeadIn` individually) to `≥ 0` — `micLeadIn` may legitimately be negative.
    private func syncMic(toSessionSource sessionSource: Double) {
        guard let micPlayer else { return }
        let fileTime = max(0, sessionSource + micLeadIn)
        let target = CMTime(seconds: fileTime, preferredTimescale: 600)
        micPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
