import AVFoundation
import Combine
import EditModel
import MediaEffects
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
    /// Uniform playback rate applied to every player (screen/camera/mic) — never a
    /// per-track rate. Uniformity is what preserves the session-time canon documented
    /// above: every track's file-time-per-session-second scales by the same factor, so
    /// `leadIn`/segment-mapping math (this header, `Timeline.sourceTime(forEdited:)`) is
    /// completely unaffected by the value — only how fast file time elapses while
    /// playing changes, not the mapping itself. Applied at `play()` time via
    /// `playImmediately(atRate:)`; live-updated on every currently-playing player when
    /// changed mid-playback (`didSet`) so a speed change takes effect immediately
    /// instead of waiting for the next `play()`. Seeking/pausing logic is untouched.
    @Published public var playbackRate: Float = 1.0 {
        didSet {
            guard isPlaying else { return }
            // Only touch a player that is *currently playing* (`rate > 0`) — not every
            // player unconditionally. `screenPlayer` is authoritative for `isPlaying`
            // (its rate is what `play()`/`pause()` actually drive), but `cameraPlayer`/
            // `micPlayer` can independently be mid-precise-seek (`seekThenPlay`, still
            // rate 0 while awaiting its completion handler) or deliberately held on their
            // last frame at rate 0 (`TrackPlaybackClamp` exhausted-content case). Setting
            // `.rate` directly on either of those here would wake it — starting playback
            // early and bypassing `seekThenPlay`'s `playbackGeneration` guard, or waking
            // an aux player `play()` deliberately parked at its last frame. A player
            // already playing at rate 0 doesn't exist (that's what `isPlaying` tracks at
            // the controller level, but a genuinely playing aux player always has
            // `rate > 0`), so this check is exactly "was this player actually moving".
            updateSegmentPlayback()
        }
    }

    public let screenPlayer: AVPlayer
    public let cameraPlayer: AVPlayer?
    public private(set) var micPlayer: AVPlayer?
    /// Pixel-buffer tap on the camera player item, for the editor preview's real
    /// virtual-background rendering (`PreviewPlayerView.CameraBubbleEffectView`) — `nil`
    /// whenever there's no camera track. BGRA to match the live bubble compositor's
    /// (`CameraPreviewWindowController`) pixel format, so both paths feed the exact same
    /// `CameraEffectCompositor` code with no format conversion drift between them.
    public let cameraVideoOutput: AVPlayerItemVideoOutput?

    private let viewModel: EditorViewModel
    /// Session-time offset of the screen track's own file t=0 — see the type doc comment.
    /// Exposed (not `private`) so the timeline's filmstrip can convert a segment's session
    /// time into `screenPlayer`'s own file time without re-deriving the anchor math.
    public let screenLeadIn: Double
    private let cameraLeadIn: Double
    /// Mic track's own session-time offset — see the type doc comment. `@Published` (not
    /// merely `public private(set)`) so `WaveformLane` (an `@ObservedObject` observer of
    /// this controller) redraws once the async duration probe below corrects an initially
    /// wrong value, instead of staying stuck with the pre-probe estimate.
    @Published public private(set) var micLeadIn: Double
    private var timeObserverToken: Any?
    private var audioMixCancellable: AnyCancellable?
    /// Fires once a second while `isPlaying`, logging screen/camera rate + camera
    /// position — diagnostics for the camera-bubble-stays-static bug (see `play()`'s doc
    /// comment). Started in `play()`, stopped in `pause()`/`deinit`.
    private var diagnosticsTimer: Timer?
    /// Invalidates asynchronous auxiliary-track seek completions from an older play
    /// request. Without this guard, a completion from before a scrub/pause could call
    /// `playImmediately` later and restart the mic at a stale position.
    private var playbackGeneration: UInt = 0
    /// Actual (probed) content duration for `cameraPlayer`'s/`micPlayer`'s file, in
    /// seconds — `nil` until the async probe in `init` completes (or if it fails). Used by
    /// `TrackPlaybackClamp` to detect when a requested playback position falls beyond a
    /// track's own recorded content (see `play()`'s doc comment for why this matters).
    private var cameraDuration: Double?
    private var micDuration: Double?

    /// How far (in seconds) the observed source time may drift from the edited timeline's
    /// expected source time before we treat it as "inside a cut" and seek past it.
    private static let segmentSkipTolerance: Double = 0.02

    /// How close to the end of the edited timeline counts as "reached the end" (pause).
    private static let endOfTimelineTolerance: Double = 0.05

    /// Seek tolerance used for in-flight scrub seeks (`precise: false`) — cheap enough
    /// (~2 frames at 30fps) that AVFoundation can keep up with a fast mouse drag without
    /// queuing up seeks, while still being visually indistinguishable from an exact seek.
    private static let scrubTolerance = CMTime(value: 1, timescale: 15)

    public init(viewModel: EditorViewModel, screenURL: URL, screenAsset: AVAsset? = nil,
                screenLeadInOverride: Double? = nil, cameraURL: URL?, cameraAsset: AVAsset? = nil,
                micURL: URL? = nil,
                screenStartHostTime: Double?, cameraStartHostTime: Double?,
                micStartHostTime: Double? = nil, sessionStartHostTime: Double? = nil) {
        self.viewModel = viewModel
        self.screenLeadIn = screenLeadInOverride
            ?? Self.leadIn(sessionStart: sessionStartHostTime, trackStart: screenStartHostTime)
        self.cameraLeadIn = viewModel.manifest.hasChunkTimeline(for: .camera) ? 0
            : Self.leadIn(sessionStart: sessionStartHostTime, trackStart: cameraStartHostTime)
        self.micLeadIn = viewModel.manifest.hasChunkTimeline(for: .microphone) ? 0
            : MicLeadInRecovery.leadIn(manifest: viewModel.manifest)
        self.screenPlayer = AVPlayer(playerItem: AVPlayerItem(asset: screenAsset ?? AVURLAsset(url: screenURL)))

        if cameraAsset != nil || cameraURL != nil {
            let resolvedCameraAsset = cameraAsset ?? AVURLAsset(url: cameraURL!)
            let camera = AVPlayer(playerItem: AVPlayerItem(asset: resolvedCameraAsset))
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

        refreshPrivacyRegions()
        applyAudioMix(viewModel.effectiveAudioMix)

        if cameraAsset != nil || cameraURL != nil {
            // Fire-and-forget: logs whether AVFoundation itself considers the recorded
            // camera file playable at all, and probes its actual duration — needed by
            // `TrackPlaybackClamp` (see `play()`'s doc comment) to detect a track whose
            // content is shorter than the edited timeline. Both without blocking this
            // (synchronous) init; `cameraDuration` simply stays `nil` (treated as unknown,
            // i.e. "not exhausted" — old behavior) for any seek/play that races ahead of
            // this completing.
            Task { @MainActor [weak self] in
                let asset = cameraAsset ?? AVURLAsset(url: cameraURL!)
                let playable = (try? await asset.load(.isPlayable)) ?? false
                let duration = (try? await asset.load(.duration).seconds).flatMap { $0.isFinite ? $0 : nil }
                FileLog.log("PlayerController.init: camera asset isPlayable=\(playable) duration=\(duration.map { String($0) } ?? "unknown")")
                self?.cameraDuration = duration
            }
        }

        if let micURL {
            Task { @MainActor [weak self] in
                let asset = AVURLAsset(url: micURL)
                let duration = (try? await asset.load(.duration).seconds).flatMap { $0.isFinite ? $0 : nil }
                self?.micDuration = duration
                if let duration, !viewModel.manifest.hasChunkTimeline(for: .microphone) {
                    self?.micLeadIn = MicLeadInRecovery.leadIn(manifest: viewModel.manifest,
                                                              fileDuration: duration)
                }
            }
        }

        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserverToken = screenPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.handleTick(fileTime: time.seconds)
            }
        }
        audioMixCancellable = viewModel.$state
            .sink { [weak self] state in
                self?.applyAudioMix(AudioMixState.effective(state.audioMix), segments: state.segments)
            }
    }

    /// Applies the same non-destructive track mix used by export. The screen player owns
    /// legacy embedded audio or the separately composed system-audio timeline; the mic
    /// player remains independent, so neither control changes the source files.
    public func applyAudioMix(_ mix: AudioMixState, segments: [EditSegment]? = nil) {
        let value = AudioMixState.effective(mix)
        let segmentMuted = Timeline.segment(atEdited: viewModel.playheadEdited,
                                            in: segments ?? viewModel.state.segments)?.muted ?? false
        screenPlayer.volume = value.systemMuted || segmentMuted ? 0 : Float(value.systemGain)
        micPlayer?.volume = value.microphoneMuted || segmentMuted ? 0 : Float(value.microphoneGain)
    }

    private func updateSegmentPlayback() {
        let speed = Float(Timeline.segment(atEdited: viewModel.playheadEdited,
                                           in: viewModel.state.segments)?.speed ?? 1)
        let rate = playbackRate * speed
        if screenPlayer.rate > 0, screenPlayer.rate != rate { screenPlayer.rate = rate }
        if let cameraPlayer, cameraPlayer.rate > 0, cameraPlayer.rate != rate { cameraPlayer.rate = rate }
        if let micPlayer, micPlayer.rate > 0, micPlayer.rate != rate { micPlayer.rate = rate }
        applyAudioMix(viewModel.effectiveAudioMix)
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
    ///
    /// ROOT CAUSE FOUND (this pass): none of the above — the compositor never touches
    /// playback state, confirmed by an isolated repro (bare `AVPlayer` + `playImmediately`,
    /// no video output, no compositor at all) that reproduced the *exact* same freeze
    /// position against a real recorded `camera.mp4`. That freeze position was, in every
    /// case, exactly the file's own probed duration (`qreata-smoke sync-check` independently
    /// confirms these are "DESYNC" projects — the camera track's mapped range exceeds its
    /// file's actual content). The real mechanism: when the requested session position maps
    /// to a camera file-time at/past the track's own end, seeking there and calling
    /// `playImmediately(atRate:)` anyway makes `AVPlayer` play for a beat and then
    /// auto-pause under its default `actionAtItemEnd == .pause` — `rate` silently drops to
    /// 0 within about a second, with `reasonForWaitingToPlay == nil` and no buffer-stall
    /// flags set, which is indistinguishable from a genuine stall by reading diagnostics
    /// alone. `TrackPlaybackClamp` (in `EditModel`, pure/tested) detects this case ahead of
    /// seeking so `seekThenPlay`/`syncCamera`/`syncMic` can hold the track's last frame
    /// *deliberately* — seek to its end and skip `playImmediately` — instead of relying on
    /// that incidental `AVPlayer` behavior.
    public func play() {
        playbackGeneration &+= 1
        let generation = playbackGeneration
        isPlaying = true
        logCameraPlaybackState(context: "play() begin")
        // The edited playhead is authoritative here. Immediately after a scrub, AVPlayer's
        // asynchronous seek may still report its old currentTime (often file zero). Using
        // that stale value to position mic/camera makes video land at the released frame
        // while audio restarts from the beginning.
        let sessionSource = viewModel.playheadSource
        seekScreen(toSessionSource: sessionSource)
        seekThenPlay(cameraPlayer, toSessionSource: sessionSource, leadIn: cameraLeadIn,
                    duration: cameraDuration, label: "camera", generation: generation)
        seekThenPlay(micPlayer, toSessionSource: sessionSource, leadIn: micLeadIn,
                    duration: micDuration, label: "mic", generation: generation)
        let segmentSpeed = Float(Timeline.segment(atEdited: viewModel.playheadEdited,
                                                  in: viewModel.state.segments)?.speed ?? 1)
        screenPlayer.playImmediately(atRate: playbackRate * segmentSpeed)
        applyAudioMix(viewModel.effectiveAudioMix)
        startDiagnosticsTimer()
    }

    /// Seeks `player` to `sessionSource + leadIn`, clamped to `duration` via
    /// `TrackPlaybackClamp` (see `play()`'s doc comment), and once that seek's completion
    /// handler fires, either calls `playImmediately(atRate: 1.0)` (content available) or
    /// deliberately leaves the player paused, holding its last frame (content exhausted).
    /// The completion handler isn't guaranteed to run on the main actor, so it hops back
    /// explicitly before touching `player` again.
    private func seekThenPlay(_ player: AVPlayer?, toSessionSource sessionSource: Double,
                              leadIn: Double, duration: Double?, label: String,
                              generation: UInt) {
        guard let player else { return }
        let clamped = TrackPlaybackClamp.target(sessionSource: sessionSource, leadIn: leadIn, duration: duration)
        let target = CMTime(seconds: clamped.fileTime, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor in
                guard let self, finished, self.isPlaying,
                      generation == self.playbackGeneration else {
                    FileLog.log("PlayerController.seekThenPlay: ignored stale/cancelled \(label) completion generation=\(generation) finished=\(finished)")
                    return
                }
                if clamped.exhausted {
                    FileLog.log("PlayerController.seekThenPlay: \(label) content exhausted at \(clamped.fileTime)s (duration=\(duration.map { String($0) } ?? "unknown")), holding last frame — not calling playImmediately")
                } else {
                    let speed = Float(Timeline.segment(atEdited: self.viewModel.playheadEdited,
                                                       in: self.viewModel.state.segments)?.speed ?? 1)
                    player?.playImmediately(atRate: self.playbackRate * speed)
                    FileLog.log("PlayerController.seekThenPlay: \(label) seek completion finished=\(finished), called playImmediately")
                }
                if label == "camera" {
                    self.logCameraPlaybackState(context: "seekThenPlay completion")
                }
            }
        }
    }

    public func pause() {
        playbackGeneration &+= 1
        screenPlayer.pause()
        cameraPlayer?.pause()
        micPlayer?.pause()
        isPlaying = false
        stopDiagnosticsTimer()
    }

    /// Explicit stop for embedded hosting: the editor screen (`EditorScreenView`) calls
    /// this from `MainWindowModel.editorTeardown` when navigating away from `.editor`,
    /// rather than relying on `deinit` alone. SwiftUI view teardown does not pin down
    /// exactly when the last strong reference to a `PlayerController` is released (ARC-
    /// dependent — e.g. an in-flight closure elsewhere in the view chain could keep it
    /// alive briefly), so this stops playback and tears down the periodic time observer
    /// deterministically, on navigation, instead of waiting for `deinit`. Idempotent and
    /// safe to call more than once — including from `deinit` itself, which still runs
    /// afterward and finds nothing left to tear down.
    public func shutdown() {
        pause()
        if let timeObserverToken {
            screenPlayer.removeTimeObserver(timeObserverToken)
            self.timeObserverToken = nil
        }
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

    /// Seeks all players to the session time that `edited` maps to (through the current
    /// segment list). `precise: false` — used while a scrub drag is in flight, on every
    /// `onChanged` — lets `AVPlayer` snap to the nearest readily-available frame
    /// (`Self.scrubTolerance`) instead of decoding the exact requested frame, which is
    /// the difference between a scrub that tracks the cursor smoothly and one that stutters
    /// behind it. The final seek of a drag (`onEnded`) must still call this with
    /// `precise: true` (the default) so playback resumes from the exact position the user
    /// released on, not wherever the last tolerant seek happened to land.
    private var screenRebuildGeneration = 0

    public func rebuildScreenForFreezes() async {
        screenRebuildGeneration += 1
        let generation = screenRebuildGeneration
        let position = viewModel.playheadEdited
        pause()
        do {
            let playback = try await ScreenPlaybackAssetBuilder.build(projectURL: viewModel.projectURL,
                manifest: viewModel.manifest, freezeRanges: viewModel.state.screenFreezeRanges ?? [],
                trackEdits: viewModel.state.trackMediaEdits ?? [])
            guard generation == screenRebuildGeneration else { return }
            let micURL = try await MicrophoneTimelineMaterializer.url(projectURL: viewModel.projectURL,
                manifest: viewModel.manifest, trackEdits: viewModel.state.trackMediaEdits ?? [])
            guard generation == screenRebuildGeneration else { return }
            let duration = if let micURL { try? await AVURLAsset(url: micURL).load(.duration).seconds } else { nil as Double? }
            guard generation == screenRebuildGeneration else { return }
            objectWillChange.send()
            viewModel.microphonePlaybackURL = micURL
            micDuration = duration
            if let micURL {
                if micPlayer == nil { micPlayer = AVPlayer() }
                micPlayer?.automaticallyWaitsToMinimizeStalling = false
                micPlayer?.replaceCurrentItem(with: AVPlayerItem(url: micURL))
            } else {
                micPlayer?.pause()
                micPlayer = nil
            }
            screenPlayer.replaceCurrentItem(with: AVPlayerItem(asset: playback.asset))
            refreshPrivacyRegions()
            seek(toEdited: position)
        } catch {
            viewModel.lastRejection = error.localizedDescription
            viewModel.rejectionSeq += 1
        }
    }

    public func refreshPrivacyRegions() {
        guard let item = screenPlayer.currentItem else { return }
        objectWillChange.send()
        item.videoComposition = PrivacyRenderer.composition(asset: item.asset,
            regions: viewModel.previewPrivacyRegions, leadIn: screenLeadIn)
        if item.status == .readyToPlay, !isPlaying {
            screenPlayer.seek(to: item.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    public func seek(toEdited edited: Double, precise: Bool = true) {
        let sourceTime = Timeline.sourceTime(forEdited: edited, in: viewModel.state.segments)
        seekScreen(toSessionSource: sourceTime, precise: precise)
        syncCamera(toSessionSource: sourceTime, precise: precise)
        syncMic(toSessionSource: sourceTime, precise: precise)
        viewModel.playheadEdited = edited
        updateSegmentPlayback()
    }

    // MARK: - Tick handling

    private func handleTick(fileTime: Double) {
        guard fileTime.isFinite else { return }
        let sourceTime = fileTime - screenLeadIn
        let segments = viewModel.state.segments
        let editedTime = Timeline.editedTime(forSource: sourceTime, in: segments)
        viewModel.playheadEdited = editedTime
        updateSegmentPlayback()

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
        // Select the next retained source interval directly. A cut skip must not
        // round-trip through edited time, where floating-point boundary rounding
        // could otherwise send playback back to the segment it just finished.
        let expectedSource = segments.first(where: { sourceTime < $0.end })
            .map { max(sourceTime, $0.start) } ?? segments.last?.end ?? 0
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

    private func seekScreen(toSessionSource sessionSource: Double, precise: Bool = true) {
        let fileTime = max(0, sessionSource + screenLeadIn)
        let target = CMTime(seconds: fileTime, preferredTimescale: 600)
        let tolerance = precise ? CMTime.zero : Self.scrubTolerance
        screenPlayer.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    /// Positions the camera player so it stays in sync with the screen player, at the same
    /// session-time instant. Clamps the final file time via `TrackPlaybackClamp` — both to
    /// `≥ 0` (`cameraLeadIn` may legitimately be negative) and, when `cameraDuration` is
    /// known, to the track's own content end (see `play()`'s doc comment: seeking past a
    /// short/desynced camera file's end is what triggers `AVPlayer`'s incidental
    /// auto-pause-at-end freeze).
    private func syncCamera(toSessionSource sessionSource: Double, precise: Bool = true) {
        guard let cameraPlayer else { return }
        let clamped = TrackPlaybackClamp.target(sessionSource: sessionSource, leadIn: cameraLeadIn, duration: cameraDuration)
        let target = CMTime(seconds: clamped.fileTime, preferredTimescale: 600)
        let tolerance = precise ? CMTime.zero : Self.scrubTolerance
        cameraPlayer.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    /// Positions the mic player so it stays in sync with the screen player, at the same
    /// session-time instant. Clamps the final file time via `TrackPlaybackClamp` — same
    /// rationale as `syncCamera`.
    private func syncMic(toSessionSource sessionSource: Double, precise: Bool = true) {
        guard let micPlayer else { return }
        let clamped = TrackPlaybackClamp.target(sessionSource: sessionSource, leadIn: micLeadIn, duration: micDuration)
        let target = CMTime(seconds: clamped.fileTime, preferredTimescale: 600)
        let tolerance = precise ? CMTime.zero : Self.scrubTolerance
        micPlayer.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }
}
