import AVFoundation
import EditModel
import Foundation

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

    private let viewModel: EditorViewModel
    private let screenLeadIn: Double
    private let cameraLeadIn: Double
    private let micLeadIn: Double
    private var timeObserverToken: Any?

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
            self.cameraPlayer = camera
        } else {
            self.cameraPlayer = nil
        }

        if let micURL {
            let mic = AVPlayer(url: micURL)
            mic.volume = 1.0
            self.micPlayer = mic
        } else {
            self.micPlayer = nil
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

    /// Diagnosed bug: the camera bubble rendered a static frame while the screen kept
    /// playing. Root cause was a classic `AVPlayer` race — `syncCamera`/`syncMic` issue an
    /// exact (`toleranceBefore/After: .zero`) `seek(to:)`, which is asynchronous and, for
    /// an exact seek, can take a while to actually land; calling `.play()` immediately
    /// afterward (as this method used to, right after `syncCamera`/`syncMic`) can race
    /// AVFoundation's internal "resume after seek" bookkeeping and leave the player parked
    /// at rate 0 even though `.play()` was called — this was especially likely to bite the
    /// negative-`leadIn` clamp-to-0 path (playhead near session start, camera/mic clamped
    /// to file time 0), but isn't limited to it. Screen never hit this because `play()`
    /// never seeks it (only `.play()`s it directly). Fix: for camera/mic specifically,
    /// `.play()` only after their seek's completion handler fires, guaranteeing the seek
    /// has actually landed first.
    public func play() {
        let sessionSource = screenPlayer.currentTime().seconds - screenLeadIn
        seekThenPlay(cameraPlayer, toSessionSource: sessionSource, leadIn: cameraLeadIn)
        seekThenPlay(micPlayer, toSessionSource: sessionSource, leadIn: micLeadIn)
        screenPlayer.play()
        isPlaying = true
    }

    /// Seeks `player` to `sessionSource + leadIn` (clamped to `≥ 0`, same formula as
    /// `syncCamera`/`syncMic`) and calls `.play()` only once that seek's completion
    /// handler fires — see `play()`'s doc comment for why this matters. The completion
    /// handler isn't guaranteed to run on the main actor, so it hops back explicitly
    /// before touching `player` again.
    private func seekThenPlay(_ player: AVPlayer?, toSessionSource sessionSource: Double, leadIn: Double) {
        guard let player else { return }
        let fileTime = max(0, sessionSource + leadIn)
        let target = CMTime(seconds: fileTime, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak player] _ in
            Task { @MainActor in
                player?.play()
            }
        }
    }

    public func pause() {
        screenPlayer.pause()
        cameraPlayer?.pause()
        micPlayer?.pause()
        isPlaying = false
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
        // source time the edited position actually maps to.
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
