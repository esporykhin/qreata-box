import Foundation
import QuartzCore
import EditModel
import os

/// One track's outcome from the concurrent `start()` fan-out in `RecordingSession.start`
/// — `recorder`/`file` identify which track this is (for logging/cleanup), `result` is
/// either the elapsed startup time (ms) or the error it threw. Plain `Result` isn't used
/// standalone because `withTaskGroup` needs a single concrete `Sendable` return type per
/// child task, and this bundles the recorder+file identity alongside it.
private struct TrackStartOutcome: @unchecked Sendable {
    let recorder: TrackRecorder
    let file: String
    let result: Result<Double, Error>
}

public struct RecordingTracks {
    public let screen: TrackRecorder
    public let camera: TrackRecorder?
    public let mic: TrackRecorder?
    public init(screen: TrackRecorder, camera: TrackRecorder? = nil,
                mic: TrackRecorder? = nil) {
        self.screen = screen; self.camera = camera; self.mic = mic
    }
}

/// Orchestrates a multi-track recording: routes each `TrackRecorder` to its canonical
/// output file, tracks elapsed time via an injected clock, and assembles the
/// `.qreataproj` package on stop.
public final class RecordingSession {
    private static let logger = Logger(subsystem: "ru.qreata.studio", category: "recorder")

    /// Ceiling for each track's `stop()` in `stopAllTracksCollectingFirstError`. A live
    /// repro found `RecordingSession.stop()` hanging with `"SessionHandleLive.stop: begin"`
    /// as the last log line — the hang was inside a track's own `stop()` (camera, in that
    /// repro) with nothing here bounding it; `ScreenTrackRecorderLive`'s own internal
    /// per-stage timeouts don't help if the hang is in a *different* track, or anywhere
    /// `RecordingSession` calls `stop()` without itself timing out.
    private static let trackStopTimeout: Double = 6

    private let store: ProjectStore
    private let tracks: RecordingTracks
    private let configuration: RecordingConfiguration
    /// Seeds `edit.json`'s `cameraLayer` on `stop()` — see `ProjectStore.create`'s doc
    /// comment. Built by the caller (`SessionHandleLive`, from `configuration.cameraBackground`)
    /// rather than derived here, so this type stays agnostic of the "sensible defaults"
    /// (shape/position/size) a first camera layer should have. `var` (not `let`): the
    /// live bubble's background-switcher control (see `updateCameraBackground(_:)`) can
    /// change the effect mid-recording, after this was first built at `start()` time.
    private var initialCameraLayer: CameraLayer?
    /// Seeds `edit.json`'s `cursorLayer` on `stop()`, the same way `initialCameraLayer`
    /// seeds `cameraLayer` — `nil` (the common case: `RecorderViewModel.cursorEnabled`
    /// defaults `true`, which needs no explicit layer) leaves the editor's own default
    /// untouched.
    private let initialCursorLayer: CursorLayer?
    private let clock: () -> Double
    private let now: () -> String

    private var projectURL: URL?
    /// Durable, additive state for an in-progress project.  This is intentionally kept
    /// separate from `ProjectManifest`: a manifest still means the ordinary stop path
    /// completed, while this journal lets a relaunch find a take whose writers were cut
    /// off by termination.
    /// Owns every post-start journal mutation, including callbacks coming from rolling
    /// media finalizers.  A single owner is essential: otherwise a pause/stop rewrite can
    /// race a just-sealed screen chunk and resurrect it as `.open`.
    private var recordingJournalCoordinator: RecordingJournalCoordinator?
    private var dimensions = Dimensions(width: 0, height: 0)
    private var startTime: Double?
    public var cursor = CursorEventAccumulator()

    /// `true` between a `pause()` and its matching `resume()`. Read-only from outside so
    /// callers (e.g. the recorder view model) can drive pause/resume UI state.
    public private(set) var isPaused = false
    /// Sum of every closed pause's duration so far, in clock units. Excluded from `elapsed()`.
    private var pausedAccumulated: Double = 0
    /// Clock reading at the start of the currently-open pause, if any.
    private var pauseStartedAt: Double?

    public init(store: ProjectStore, tracks: RecordingTracks,
                configuration: RecordingConfiguration,
                initialCameraLayer: CameraLayer? = nil,
                initialCursorLayer: CursorLayer? = nil,
                clock: @escaping () -> Double = { CACurrentMediaTime() },
                now: @escaping () -> String = { ISO8601DateFormatter().string(from: Date()) }) {
        self.store = store; self.tracks = tracks
        self.configuration = configuration; self.initialCameraLayer = initialCameraLayer
        self.initialCursorLayer = initialCursorLayer
        self.clock = clock; self.now = now
    }

    /// Session time so far, excluding every paused interval (closed or currently open). A
    /// currently-open pause freezes the result at `pauseStartedAt − startTime −
    /// pausedAccumulated` regardless of how much wall-clock time has passed since — the same
    /// `clock()` reading cancels out of both the "now" and "open pause length" terms below,
    /// so repeated calls while paused (e.g. a cursor event recorded mid-pause) all see the
    /// same frozen value.
    public func elapsed() -> Double {
        guard let startTime else { return 0 }
        let sample = clock()
        let openPause = isPaused ? sample - (pauseStartedAt ?? sample) : 0
        return sample - startTime - pausedAccumulated - openPause
    }

    /// Opens a pause: only while actively recording and not already paused (checked before
    /// touching the clock, so a redundant `pause()` call costs nothing). Propagates to every
    /// track so screen/camera/mic each stop producing samples.
    public func pause() async {
        guard startTime != nil, !isPaused else { return }
        pauseStartedAt = clock()
        isPaused = true
        await forEachTrack { await $0.pause() }
        // `pauseStartedAt` is already sampled above, so use it rather than calling
        // `elapsed()` (which would consume another injected clock tick and, more
        // importantly, make the checkpoint disagree with the pause boundary).
        let checkpointDuration = (pauseStartedAt ?? 0) - (startTime ?? 0) - pausedAccumulated
        checkpointRecoveryState(lifecycle: .paused, duration: checkpointDuration)
    }

    /// Closes the currently-open pause (folding its duration into `pausedAccumulated`) and
    /// resumes every track. No-op if not currently paused.
    public func resume() async {
        guard isPaused, let pauseStartedAt else { return }
        pausedAccumulated += clock() - pauseStartedAt
        self.pauseStartedAt = nil
        isPaused = false
        await forEachTrack { await $0.resume() }
        // Do not resample `clock()` here: the recovery duration was frozen at pause and
        // the active session will update it again at the next pause/stop checkpoint.
        checkpointRecoveryState(lifecycle: .recording)
    }

    /// Updates the recorded project's initial camera-layer background, mid-recording — the
    /// live bubble's background-switcher control (`CameraPreviewWindowController`'s hover
    /// pill) calls through `SessionHandleLive.updateCameraBackground(_:)` to here whenever
    /// the user cycles the effect while recording, so whatever's selected when `stop()`
    /// runs (not just what was chosen before `start()`) is what lands in `edit.json`. A
    /// no-op when there's no camera track — nothing to seed a layer for.
    public func updateCameraBackground(_ effect: CameraBackgroundEffect?) {
        guard tracks.camera != nil else { return }
        if var layer = initialCameraLayer {
            layer.background = effect
            initialCameraLayer = layer
        } else if let effect {
            initialCameraLayer = CameraLayer(enabled: true, shape: .circle, x: 85, y: 85, size: 20,
                                             hiddenRanges: [], background: effect)
        }
    }

    private func forEachTrack(_ action: (TrackRecorder) async -> Void) async {
        for (recorder, _) in activeTracks() {
            await action(recorder)
        }
    }

    /// Total wall-clock latency from `start()` being called to `sessionStartHostTime`
    /// actually being set (i.e. every track live) — logged by `FileLog` in `start()` below.
    /// Exposed (not just logged) so a caller that wants to report/assert on it can, without
    /// scraping the log file.
    public private(set) var lastStartLatencyMillis: Double?

    /// Set by the most recent `stop()` when its verdict was `.partial` (some usable media,
    /// some not) — a Russian message describing which track(s) fell short, e.g. "Экран
    /// записался только до 6:20 — запись прервалась. Камера записана целиком. Звук записан
    /// целиком." `nil` after a clean stop (`.success`) or when `stop()` hasn't run yet.
    /// `SessionHandleLive`/`RecorderViewModel` read this to show a warning instead of
    /// treating the recording as an outright failure — see `RecordingOutcomeAggregator`'s
    /// doc comment for the incident this fixes.
    public private(set) var lastStopWarning: String?

    public func start(projectURL: URL, dimensions: Dimensions) async throws {
        self.projectURL = projectURL
        self.dimensions = dimensions
        let journal = RecordingJournal.initial(dimensions: dimensions,
                                               fps: configuration.fps,
                                               hasCamera: tracks.camera != nil,
                                               hasMic: tracks.mic != nil,
                                               hasSystemAudio: configuration.mode == .screen,
                                               recordingMode: configuration.mode,
                                               cameraCanvasFormat: configuration.mode == .cameraOnly
                                                   ? configuration.cameraCanvasFormat : nil,
                                               now: now())
        // The recovery skeleton lands before a single media writer is touched.  If any
        // track then fails to start, the partial project remains discoverable instead of
        // disappearing just because `project.json` has not been created yet.
        try store.beginRecording(at: projectURL, journal: journal,
                                 initialCameraLayer: initialCameraLayer,
                                 initialCursorLayer: initialCursorLayer,
                                 captionsEnabled: configuration.mode == .cameraOnly ? true : nil)
        let coordinator = RecordingJournalCoordinator(store: store, projectURL: projectURL,
                                                       journal: journal, now: now)
        recordingJournalCoordinator = coordinator
        tracks.screen.setChunkReporter { [weak coordinator] chunk in
            coordinator?.report(chunk)
        }
        tracks.camera?.setChunkReporter { [weak coordinator] chunk in
            coordinator?.report(chunk)
        }
        tracks.mic?.setChunkReporter { [weak coordinator] chunk in
            coordinator?.report(chunk)
        }
        // Wall-clock (`CACurrentMediaTime()` directly, NOT the injected `clock` closure)
        // for the FileLog diagnostics below — purely for human-readable timing, so it must
        // never perturb how many times `clock()` itself is called: tests inject a
        // deterministic, finite sequence of `clock()` readings (`elapsed()`/`stop()`'s
        // duration math depends on exactly one `clock()` call landing in `startTime`
        // below), and extra calls here would silently consume values meant for later ones.
        let overallStart = CACurrentMediaTime()
        // Every track's `start()` used to be awaited one after another — a live repro
        // measured camera (9.4s) + mic (0.7s) + screen (3.1s) summing to the ENTIRE
        // 13.2s total start latency, because that's literally what sequential awaiting
        // does: total = sum(track), not max(track). Tracks don't depend on each other to
        // start (each negotiates its own device/session), so they now start CONCURRENTLY
        // — total ends up ≈ max(track) instead. `startTime` is still stamped only once
        // EVERY track has confirmed live (below, after this whole block), and a failure
        // in any one track still stops every track that DID succeed before rethrowing —
        // same invariants as the old sequential version, just parallel underneath.
        let orderedTracks = startOrderedTracks()
        let outcomes = await withTaskGroup(of: TrackStartOutcome.self) { group in
            for (recorder, file) in orderedTracks {
                let boxedRecorder = UncheckedSendableBox(recorder)
                group.addTask {
                    let trackStart = CACurrentMediaTime()
                    do {
                        try await boxedRecorder.value.start(outputURL: projectURL.appendingPathComponent(file))
                        let trackMillis = (CACurrentMediaTime() - trackStart) * 1000
                        return TrackStartOutcome(recorder: boxedRecorder.value, file: file, result: .success(trackMillis))
                    } catch {
                        return TrackStartOutcome(recorder: boxedRecorder.value, file: file, result: .failure(error))
                    }
                }
            }
            var collected: [TrackStartOutcome] = []
            for await outcome in group { collected.append(outcome) }
            return collected
        }

        var succeeded: [TrackRecorder] = []
        var firstError: Error?
        for outcome in outcomes {
            switch outcome.result {
            case .success(let trackMillis):
                FileLog.log(String(format: "RecordingSession.start: %@ live after %.0fms", outcome.file, trackMillis))
                succeeded.append(outcome.recorder)
            case .failure(let error):
                FileLog.log("RecordingSession.start: \(outcome.file) failed to start: \(String(describing: error))")
                if firstError == nil { firstError = error }
            }
        }
        if let firstError {
            // Best-effort: stop whatever DID start so nothing is left running/writing —
            // same "no orphaned tracks" contract the old sequential catch block had.
            for recorder in succeeded.reversed() { try? await recorder.stop() }
            markStartupFailure(outcomes: outcomes)
            throw firstError
        }
        // Measured after every track has actually started writing, so slow-to-initialize
        // recorders (SCK stream setup, camera session configuration) don't get counted into
        // the recording's elapsed duration or shift cursor timestamps relative to the media.
        startTime = clock()
        checkpointTrackAnchors()
        let totalMillis = (CACurrentMediaTime() - overallStart) * 1000
        lastStartLatencyMillis = totalMillis
        FileLog.log(String(format: "RecordingSession.start: all tracks live, total start latency %.0fms", totalMillis))
    }

    /// `activeTracks()`'s screen-first order, but camera/mic moved ahead of screen — see
    /// `start()`'s doc comment for why. Kept separate from `activeTracks()` itself:
    /// `stop()`/`logFinalizedFileSizes()` still want screen-first (unrelated to this
    /// startup-latency fix, no reason to disturb their own ordering).
    private func startOrderedTracks() -> [(TrackRecorder, String)] {
        var list: [(TrackRecorder, String)] = []
        if let camera = tracks.camera { list.append((camera, "camera.mp4")) }
        if let mic = tracks.mic { list.append((mic, "mic.m4a")) }
        list.append((tracks.screen, "screen.mp4"))
        return list
    }

    /// Stops every active track — continuing through the rest even if one throws (or hangs
    /// and times out at the track level; see `ScreenTrackRecorderLive`'s own stop timeouts)
    /// — then *always* persists the manifest + cursor timeline for whatever files exist
    /// before surfacing any failure. A stuck/failing screen track must not orphan the whole
    /// project (no manifest at all) the way it did before this fix: mic/camera would
    /// finalize fine but `stop()` would still be hung on the screen track, and the manifest
    /// write it never reached.
    ///
    /// Per-track outcomes now feed `RecordingOutcomeAggregator` (see its doc comment for the
    /// real incident this closes) instead of `stop()` throwing on the first track error it
    /// sees: a track whose `stop()` call itself threw with no usable file counts as
    /// `.failed`, but a track that flagged a non-fatal `recordingWarning` (its `stop()` call
    /// succeeded, the file is usable, just incomplete — e.g. `ScreenTrackRecorderLive`
    /// surfacing a mid-recording SCK stream death) counts as `.partial`, which is still
    /// "usable" for the purposes of the overall verdict. `stop()` only throws now when
    /// NOTHING usable was captured (`.totalFailure`); a `.partial` verdict still returns the
    /// project URL normally (with `lastStopWarning` set) so the editor still opens.
    public func stop() async throws -> URL {
        guard let projectURL else { throw RecordingError.writerFailed("not started") }
        let duration = elapsed()
        transitionRecoveryState(to: .finalizing, duration: duration)
        let results = await stopAllTracksAndCollectResults()
        logFinalizedFileSizes(projectURL: projectURL)
        let fileDurations = await probeFileDurations(projectURL: projectURL)
        FileLog.log("RecordingSession.stop: writing manifest")
        var manifest = ProjectManifest.standard(
            duration: duration, width: dimensions.width, height: dimensions.height,
            fps: configuration.fps, hasCamera: tracks.camera != nil,
            hasMic: tracks.mic != nil, hasCursor: true, now: now(),
            screenStartHostTime: tracks.screen.startedAtHostTime,
            cameraStartHostTime: tracks.camera?.startedAtHostTime,
            micStartHostTime: tracks.mic?.startedAtHostTime,
            sessionStartHostTime: startTime,
            screenContinuations: tracks.screen.screenContinuations,
            recordingMode: configuration.mode,
            cameraCanvasFormat: configuration.mode == .cameraOnly ? configuration.cameraCanvasFormat : nil)
        var mediaTracks: [MediaTrackDescriptor] = []
        if let screenTrack = await finalizedMediaTrack(projectURL: projectURL,
                                                        recordingTrack: .screen, role: .screen) {
            mediaTracks.append(screenTrack)
        }
        if let systemAudioTrack = await finalizedMediaTrack(projectURL: projectURL,
                                                             recordingTrack: .systemAudio, role: .systemAudio) {
            mediaTracks.append(systemAudioTrack)
        }
        if let cameraTrack = await finalizedMediaTrack(projectURL: projectURL,
                                                        recordingTrack: .camera, role: .camera) {
            mediaTracks.append(cameraTrack)
        }
        if let microphoneTrack = await finalizedMediaTrack(projectURL: projectURL,
                                                            recordingTrack: .microphone, role: .microphone) {
            mediaTracks.append(microphoneTrack)
        }
        manifest.mediaTracks = mediaTracks.isEmpty ? nil : mediaTracks
        try store.create(at: projectURL, manifest: manifest, initialCameraLayer: initialCameraLayer,
                         initialCursorLayer: initialCursorLayer,
                         captionsEnabled: configuration.mode == .cameraOnly ? true : nil)
        try store.saveCursorTimeline(cursor.timeline, to: projectURL)
        logSyncCheckVerdict(manifest: manifest, fileDurations: fileDurations)

        let verdict = RecordingOutcomeAggregator.verdict(for: results)
        lastStopWarning = RecordingOutcomeAggregator.warningMessage(for: verdict, fileDurations: fileDurations)
        FileLog.log("RecordingSession.stop: verdict \(verdict)")
        switch verdict {
        case .success, .partial:
            finalizeRecoveryState(duration: duration, results: results)
            return projectURL
        case .totalFailure(let reason):
            // Keep the journal in `.finalizing`: recovery must surface this take rather
            // than treating a manifest written for diagnostics as a successfully finished
            // recording.  Its per-track assets may still be useful to a future repair UI.
            throw RecordingError.writerFailed(reason)
        }
    }

    /// Probes every active track's actual on-disk duration once, right after every track has
    /// been stopped — shared by `logSyncCheckVerdict` (below) and `stop()`'s own
    /// `RecordingOutcomeAggregator.warningMessage(for:fileDurations:)` call, so a degraded
    /// track's partial-success message can name how far it actually got (e.g. "до 6:20")
    /// instead of only "запись прервалась". Never throws — `MediaDurationProbe` itself is
    /// already best-effort (`nil` on any probe failure).
    private func probeFileDurations(projectURL: URL) async -> [String: Double?] {
        var fileDurations: [String: Double?] = [:]
        for (_, name) in activeTracks() {
            let url = store.mediaURL(in: projectURL, file: name)
            fileDurations[name] = await MediaDurationProbe.duration(at: url)
        }
        return fileDurations
    }

    /// Convert only durable journal entries into the editor/exporter's chunk topology.
    /// The top-level `screenFile` remains for old projects, while new rolling projects get
    /// an explicit, independently playable timeline instead of silently previewing only
    /// their first five seconds.
    private func finalizedMediaTrack(projectURL: URL, recordingTrack: RecordingTrack,
                                     role: MediaTrackRole) async -> MediaTrackDescriptor? {
        let chunks = recordingJournalCoordinator?.sealedChunks(for: recordingTrack) ?? []
        let sessionOffset = sessionTimeOffset(for: recordingTrack)
        var descriptors: [MediaChunkDescriptor] = []
        for chunk in chunks {
            guard let start = chunk.sessionStartSeconds, let end = chunk.sessionEndSeconds,
                  end > start, let mediaDuration = await MediaDurationProbe.duration(
                    at: projectURL.appendingPathComponent(chunk.file)
                  ), mediaDuration > 0 else { continue }
            descriptors.append(MediaChunkDescriptor(relativePath: chunk.file, sequence: chunk.sequence,
                                                    sessionStart: start + sessionOffset,
                                                    sessionEnd: end + sessionOffset,
                                                    mediaDuration: mediaDuration, state: .sealed))
        }
        guard !descriptors.isEmpty else { return nil }
        return MediaTrackDescriptor(role: role, chunks: descriptors)
    }

    /// Track writers keep a local zero because every chunk must be independently playable.
    /// The package timeline is instead aligned by the durable host-clock anchors: a camera
    /// that started before the common session epoch legitimately begins at a negative time,
    /// and a late microphone begins with an explicit leading gap.
    private func sessionTimeOffset(for recordingTrack: RecordingTrack) -> Double {
        guard let sessionStart = startTime else { return 0 }
        let trackStart: Double?
        switch recordingTrack {
        case .screen: trackStart = tracks.screen.startedAtHostTime
        case .camera: trackStart = tracks.camera?.startedAtHostTime
        case .microphone: trackStart = tracks.mic?.startedAtHostTime
        // Screen and SCK system audio share the same PTS origin.  Their chunks therefore
        // must receive the same host-clock offset into session time; using nil here would
        // make audio drift whenever screen start and common session epoch differ.
        case .systemAudio: trackStart = tracks.screen.startedAtHostTime
        }
        return TrackSessionTimeMapper.offset(trackStartHostTime: trackStart,
                                             sessionStartHostTime: sessionStart)
    }

    private func checkpointTrackAnchors() {
        recordingJournalCoordinator?.checkpointAnchors(
            sessionStartHostTime: startTime,
            screenStartHostTime: tracks.screen.startedAtHostTime,
            cameraStartHostTime: tracks.camera?.startedAtHostTime,
            micStartHostTime: tracks.mic?.startedAtHostTime
        )
    }

    /// Runs the same validation `qreata-smoke sync-check` reports on-demand, automatically,
    /// right after every recording — so a desynced track (a bad host-time anchor, or a file
    /// that finalized shorter than the session for any other reason) is visible in
    /// `qreata.log` immediately, without the user needing to notice drift in the editor
    /// first and complain before anyone investigates. Pure verdict math lives in
    /// `EditModel.SyncCheck` (already unit-tested against real project fixtures in
    /// `SyncCheckTests`); `fileDurations` is probed once by `probeFileDurations` above and
    /// passed in here (no second AVAsset round-trip). Best-effort: never throws, so a
    /// logging failure can never turn a successful recording into a failed `stop()`.
    private func logSyncCheckVerdict(manifest: ProjectManifest, fileDurations: [String: Double?]) {
        // The legacy filenames refer only to the first five-second chunk. Comparing
        // them with the entire session duration produces a false DESYNC on every
        // rolling recording. Full verification belongs to the chunk-aware checker.
        if manifest.mediaTracks?.contains(where: { !$0.chunks.isEmpty }) == true {
            FileLog.log("RecordingSession.stop: rolling media saved; full sync verdict requires chunk-aware verification")
            return
        }
        let rows = SyncCheck.rows(manifest: manifest, fileDurations: fileDurations)
        for row in rows {
            FileLog.log("RecordingSession.stop: sync-check \(row.verdictLine)")
        }
        let verdict = rows.contains(where: { $0.exceedsFileDuration }) ? "DESYNC" : "OK"
        FileLog.log("RecordingSession.stop: sync-check VERDICT \(verdict)")
    }

    /// Aborts an in-progress recording: stops the tracks (best-effort — errors are swallowed
    /// since there's nothing useful to surface once the caller has decided to discard the
    /// recording) and removes the partial project directory instead of assembling a manifest.
    public func cancel() async {
        _ = await stopAllTracksAndCollectResults()
        if let projectURL {
            try? FileManager.default.removeItem(at: projectURL)
        }
        projectURL = nil
        recordingJournalCoordinator = nil
        startTime = nil
        isPaused = false
        pausedAccumulated = 0
        pauseStartedAt = nil
    }

    /// Stops every active track in turn, always attempting every remaining one even after a
    /// failure, and returns each track's individual outcome so the caller
    /// (`RecordingOutcomeAggregator`, via `stop()`) can decide the OVERALL verdict rather
    /// than collapsing on the first error seen. Each track's `stop()` is itself bounded by
    /// `trackStopTimeout` (`withStopStageTimeout`, shared with `ScreenTrackRecorderLive`) —
    /// a wedged track must not hang this whole loop, and thus `RecordingSession.stop()`
    /// itself, indefinitely. Logged per-track (both `os.Logger` and `FileLog`) so a hung
    /// stop can be pinpointed to a specific track.
    ///
    /// A track whose `stop()` call itself throws (or times out) has no usable file —
    /// `.failed`. A track whose `stop()` call succeeds but flags a non-fatal
    /// `recordingWarning` (file is usable, just incomplete) is `.partial`. Everything else
    /// is `.success`.
    private func stopAllTracksAndCollectResults() async -> [TrackStopResult] {
        var results: [TrackStopResult] = []
        for (recorder, name) in activeTracks().reversed() {
            Self.logger.info("stop track \(name, privacy: .public) begin")
            FileLog.log("RecordingSession.stop: \(name) begin")
            let boxedRecorder = UncheckedSendableBox(recorder)
            do {
                try await withStopStageTimeout(seconds: Self.trackStopTimeout) {
                    try await boxedRecorder.value.stop()
                }
                Self.logger.info("stop track \(name, privacy: .public) end")
                if let warning = recorder.recordingWarning {
                    FileLog.log("RecordingSession.stop: \(name) end WARNING: \(warning)")
                    results.append(TrackStopResult(name: name, outcome: .partial(reason: warning)))
                } else {
                    FileLog.log("RecordingSession.stop: \(name) end OK")
                    results.append(TrackStopResult(name: name, outcome: .success))
                }
            } catch is StopStageTimeoutError {
                Self.logger.error(
                    "stop track \(name, privacy: .public) TIMEOUT after \(Self.trackStopTimeout, privacy: .public)s")
                FileLog.log("RecordingSession.stop: \(name) TIMEOUT после \(Int(Self.trackStopTimeout))с")
                results.append(TrackStopResult(name: name, outcome: .failed(reason: "stop timeout")))
            } catch {
                Self.logger.error(
                    "stop track \(name, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                FileLog.log("RecordingSession.stop: \(name) failed: \(String(describing: error))")
                results.append(TrackStopResult(name: name, outcome: .failed(reason: String(describing: error))))
            }
        }
        return results
    }

    /// Logs each finalized track file's byte size right after all tracks have been
    /// stopped — a near-empty file (the "camera.mp4 is always ~0.3s" bug's signature) is
    /// far easier to spot in a plain byte count than by eyeballing timestamps in a log.
    private func logFinalizedFileSizes(projectURL: URL) {
        for (_, name) in activeTracks() {
            let path = projectURL.appendingPathComponent(name).path
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            let size = attributes?[.size] as? Int
            FileLog.log("RecordingSession.stop: \(name) size=\(size.map(String.init) ?? "nil (missing?)") bytes")
        }
    }

    private func activeTracks() -> [(TrackRecorder, String)] {
        var list: [(TrackRecorder, String)] = [(tracks.screen, "screen.mp4")]
        if let camera = tracks.camera { list.append((camera, "camera.mp4")) }
        if let mic = tracks.mic { list.append((mic, "mic.m4a")) }
        return list
    }

    /// Persists the cursor and a bounded amount of recovery metadata without allowing a
    /// disk error to stop/throw from the pause UI.  The initial journal is already durable;
    /// failure here is logged so an incident can be diagnosed while capture continues.
    private func checkpointRecoveryState(lifecycle: ProjectLifecycle? = nil, duration: Double? = nil) {
        guard let projectURL else { return }
        do {
            try store.saveCursorTimeline(cursor.timeline, to: projectURL)
            recordingJournalCoordinator?.checkpoint(lifecycle: lifecycle, duration: duration)
        } catch {
            FileLog.log("RecordingSession.recovery checkpoint failed: \(String(describing: error))")
        }
    }

    /// Moves the journal into an interruption-visible lifecycle state before a potentially
    /// slow operation (track finalization) begins.  A best-effort write is preferable to
    /// aborting `stop()` before tracks have been told to close their media files.
    private func transitionRecoveryState(to lifecycle: ProjectLifecycle, duration: Double) {
        recordingJournalCoordinator?.checkpoint(lifecycle: lifecycle, duration: duration)
    }

    /// Marks media assets according to their completed stop result and makes the journal
    /// non-recoverable only after the normal manifest/cursor writes have succeeded.
    private func finalizeRecoveryState(duration: Double, results: [TrackStopResult]) {
        recordingJournalCoordinator?.finalize(duration: duration, results: results)
    }

    /// A failed startup is still a recoverable incident: the skeleton, any sidecar cursor
    /// data, and any partially-created media remain on disk.  Mark only the tracks that
    /// actually threw as failed; successfully-started monolithic writers remain `open`
    /// because their emergency finalization is not proof they are playable after a crash.
    private func markStartupFailure(outcomes: [TrackStartOutcome]) {
        let failedFiles = Set(outcomes.compactMap { outcome -> String? in
            if case .failure = outcome.result { return outcome.file }
            return nil
        })
        recordingJournalCoordinator?.markStartupFailure(failedFiles: failedFiles)
    }
}
