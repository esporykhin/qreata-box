import AVFoundation
import EditModel
import Foundation
import Transcription

/// Everything one export needs: the project to read from, the edit to apply, the
/// manifest describing its source files/geometry, and where to write the final `.mp4`.
public struct ExportRequest {
    public let projectURL: URL
    public let state: EditState
    public let manifest: ProjectManifest
    public let outputURL: URL

    public init(projectURL: URL, state: EditState, manifest: ProjectManifest, outputURL: URL) {
        self.projectURL = projectURL
        self.state = state
        self.manifest = manifest
        self.outputURL = outputURL
    }
}

/// Facade over the whole export pipeline: render video (`RenderLoopLive`) → mix audio
/// (`AudioMixPlanner`/`AudioMixBuilderLive`) → mux the two together, reporting staged
/// overall progress via `ExportStages`/`ProgressMap`. Thin orchestration by design — the
/// stage boundaries and skip logic are pure and tested in `ExportStages.swift`; this file
/// (named with the `Live` suffix) is excluded from the coverage gate. `Exporter` is the
/// public name later tasks are expected to use.
public final class Exporter {
    public init() {}

    public func export(_ request: ExportRequest, progress: @escaping (Double) -> Void) async throws {
        var planningManifest = request.manifest
        if (request.state.trackMediaEdits ?? []).contains(where: { $0.role == .microphone }) {
            planningManifest.micFile = planningManifest.micFile ?? "edited-microphone.m4a"
        }
        let renderPlan = RenderPlan(state: request.state, manifest: planningManifest)
        let backgroundSpec = BackgroundSpec.parse(request.state.background, projectURL: request.projectURL)
        guard let originalScreenAsset = try await MediaAssetBuilderLive.build(projectURL: request.projectURL,
                                                                       manifest: request.manifest,
                                                                       role: .screen,
                                                                       legacyFile: request.manifest.screenFile) else {
            throw RenderError.writerFailed("project has no screen source")
        }
        let replacedScreen = try await TrackMediaEditAsset.applying(request.state.trackMediaEdits ?? [], role: .screen,
            to: originalScreenAsset, projectURL: request.projectURL, duration: request.manifest.durationSeconds,
            leadIn: renderPlan.leadIns.screen) ?? originalScreenAsset
        let screenAsset = try await ScreenFreezeAsset.applying(request.state.screenFreezeRanges ?? [],
            to: replacedScreen, leadIn: renderPlan.leadIns.screen, fps: request.manifest.fps)
        let cameraAsset = try await MediaAssetBuilderLive.build(projectURL: request.projectURL,
                                                                 manifest: request.manifest,
                                                                 role: .camera,
                                                                 legacyFile: request.manifest.cameraFile)
        let originalMicAsset = try await MediaAssetBuilderLive.build(projectURL: request.projectURL,
                                                              manifest: request.manifest,
                                                              role: .microphone,
                                                              legacyFile: request.manifest.micFile)
        let micAsset = try await TrackMediaEditAsset.applying(request.state.trackMediaEdits ?? [], role: .microphone,
            to: originalMicAsset, projectURL: request.projectURL, duration: request.manifest.durationSeconds,
            leadIn: renderPlan.leadIns.mic)
        let separateSystemAudioAsset = try await MediaAssetBuilderLive.build(projectURL: request.projectURL,
                                                                              manifest: request.manifest,
                                                                              role: .systemAudio,
                                                                              legacyFile: nil)
        // `RenderEngine` has no dependency on `Recorder` (where `ProjectStore` lives —
        // see `AudioMixBuilderLive`'s doc comment for the same rationale elsewhere in this
        // module), so this reads `cursor.json` directly rather than through it. Missing/
        // corrupt/absent (an older project, or one with no camera/screen cursor recorded)
        // all degrade to an empty timeline — same "never fails the export" policy as
        // everything else optional in this pipeline.
        let cursorTimeline = loadCursorTimeline(projectURL: request.projectURL, manifest: request.manifest)
        let transcript = loadTranscript(projectURL: request.projectURL)

        let hasSystemAudio = try await !(separateSystemAudioAsset ?? screenAsset).loadTracks(withMediaType: .audio).isEmpty
        let hasMicrophoneAudio: Bool
        if let micAsset { hasMicrophoneAudio = try await !micAsset.loadTracks(withMediaType: .audio).isEmpty }
        else { hasMicrophoneAudio = false }
        // Legacy imports can be video-only despite the planner's default system track.
        // Never send an entirely empty audio composition to AVAssetExportSession.
        let insertions = AudioMixPlanner.insertions(plan: renderPlan, segments: request.state.segments).filter {
            $0.track == .screenAudio ? hasSystemAudio : hasMicrophoneAudio
        }
        let stages = ExportStages.plan(hasAudioInsertions: !insertions.isEmpty)

        let tempDirectory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let videoURL = tempDirectory.appendingPathComponent("video.mp4")
        if Self.canPassThroughVideo(state: request.state, manifest: request.manifest,
                                    cameraAsset: cameraAsset, cursorTimeline: cursorTimeline,
                                    screenLeadIn: renderPlan.leadIns.screen) {
            do {
                try await passThroughVideo(segments: request.state.segments, leadIn: renderPlan.leadIns.screen,
                                           asset: screenAsset,
                                           outputURL: videoURL, stageRange: stages.videoRange, progress: progress)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try? FileManager.default.removeItem(at: videoURL)
                try await renderVideo(plan: renderPlan, state: request.state, background: backgroundSpec,
                                       screenAsset: screenAsset, cameraAsset: cameraAsset,
                                       cursorTimeline: cursorTimeline, transcript: transcript,
                                       outputURL: videoURL, stageRange: stages.videoRange, progress: progress)
            }
        } else {
            try await renderVideo(plan: renderPlan, state: request.state, background: backgroundSpec,
                                   screenAsset: screenAsset, cameraAsset: cameraAsset, cursorTimeline: cursorTimeline,
                                   transcript: transcript,
                                   outputURL: videoURL, stageRange: stages.videoRange, progress: progress)
        }

        guard let audioRange = stages.audioRange, let muxRange = stages.muxRange else {
            try Task.checkCancellation()
            try moveIntoPlace(from: videoURL, to: request.outputURL)
            progress(1)
            return
        }

        try Task.checkCancellation()
        let audioURL = tempDirectory.appendingPathComponent("audio.m4a")
        try await mixAudio(insertions: insertions, screenAsset: separateSystemAudioAsset ?? screenAsset, micAsset: micAsset,
                            settings: AudioMixState.effective(request.state.audioMix),
                            outputURL: audioURL, stageRange: audioRange, progress: progress)

        try Task.checkCancellation()
        try await mux(videoURL: videoURL, audioURL: audioURL, outputURL: request.outputURL,
                       stageRange: muxRange, progress: progress)
    }

    // MARK: - Stages

    private static func canPassThroughVideo(state: EditState, manifest: ProjectManifest,
                                            cameraAsset: AVAsset?, cursorTimeline: CursorTimeline,
                                            screenLeadIn: Double) -> Bool {
        guard (state.privacyRegions ?? []).isEmpty,
              (state.screenFreezeRanges ?? []).isEmpty,
              !(state.trackMediaEdits ?? []).contains(where: { $0.role == .screen }),
              !manifest.isCameraOnly, cameraAsset == nil,
              abs(screenLeadIn) < 0.001,
              state.zoomRegions.isEmpty, state.videoPadding == 0, state.videoBorderRadius == 0,
              state.captionsEnabled != true,
              state.segments.count == 1,
              state.segments[0].start == 0,
              abs(state.segments[0].end - manifest.durationSeconds) < 0.001,
              state.segments[0].speed == 1,
              !CursorLayerLogic.effective(state.cursorLayer).enabled || cursorTimeline.events.isEmpty else {
            return false
        }
        return true
    }

    /// Copy already encoded screen samples for plain cuts. AVFoundation only rewrites
    /// the container; visual effects and speed changes still use the frame renderer.
    private func passThroughVideo(segments: [EditSegment], leadIn: Double, asset: AVAsset, outputURL: URL,
                                  stageRange: ClosedRange<Double>, progress: @escaping (Double) -> Void) async throws {
        let composition = AVMutableComposition()
        guard let source = try await asset.loadTracks(withMediaType: .video).first,
              let destination = composition.addMutableTrack(withMediaType: .video,
                                         preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw RenderError.writerFailed("screen video track is missing")
        }
        destination.preferredTransform = try await source.load(.preferredTransform)
        var position = CMTime.zero
        for segment in segments {
            let fileStart = max(0, segment.start + leadIn)
            let fileEnd = max(fileStart, segment.end + leadIn)
            let missingHead = max(0, fileStart - (segment.start + leadIn))
            let range = CMTimeRange(start: CMTime(seconds: fileStart, preferredTimescale: 600),
                                    duration: CMTime(seconds: fileEnd - fileStart, preferredTimescale: 600))
            if range.duration > .zero {
                try destination.insertTimeRange(range, of: source,
                                                at: position + CMTime(seconds: missingHead, preferredTimescale: 600))
            }
            position = position + CMTime(seconds: segment.end - segment.start, preferredTimescale: 600)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw RenderError.writerFailed("could not create passthrough export session")
        }
        progress(ProgressMap.stage(0, into: stageRange))
        try await session.exportCompatible(to: outputURL, as: .mp4)
        progress(ProgressMap.stage(1, into: stageRange))
    }

    private func renderVideo(plan: RenderPlan, state: EditState, background: BackgroundSpec,
                              screenAsset: AVAsset, cameraAsset: AVAsset?, cursorTimeline: CursorTimeline,
                              transcript: Transcript?, outputURL: URL,
                              stageRange: ClosedRange<Double>, progress: @escaping (Double) -> Void) async throws {
        try await RenderLoopLive.render(plan: plan, state: state, background: background,
                                         screenAsset: screenAsset, cameraAsset: cameraAsset, cursorTimeline: cursorTimeline,
                                         transcript: transcript,
                                         outputURL: outputURL,
                                         progress: { fraction in
            progress(ProgressMap.stage(fraction, into: stageRange))
        }, isCancelled: {
            Task.isCancelled
        })
    }

    private func loadCursorTimeline(projectURL: URL, manifest: ProjectManifest) -> CursorTimeline {
        guard let cursorFile = manifest.cursorFile else { return CursorTimeline(events: []) }
        let url = projectURL.appendingPathComponent(cursorFile)
        guard let data = try? Data(contentsOf: url),
              let timeline = try? JSONDecoder().decode(CursorTimeline.self, from: data) else {
            return CursorTimeline(events: [])
        }
        return timeline
    }

    private func loadTranscript(projectURL: URL) -> Transcript? {
        let url = projectURL.appendingPathComponent("transcript.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Transcript.self, from: data)
    }

    private func mixAudio(insertions: [AudioInsertion], screenAsset: AVAsset, micAsset: AVAsset?,
                           settings: AudioMixState, outputURL: URL,
                           stageRange: ClosedRange<Double>, progress: @escaping (Double) -> Void) async throws {
        let build = try await AudioMixBuilderLive.build(insertions: insertions,
                                                        screenAsset: screenAsset,
                                                        micAsset: micAsset,
                                                        settings: settings)

        guard let session = AVAssetExportSession(asset: build.composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw RenderError.writerFailed("could not create audio export session")
        }
        session.audioMix = build.audioMix

        progress(ProgressMap.stage(0, into: stageRange))
        try await session.exportCompatible(to: outputURL, as: .m4a)
        progress(ProgressMap.stage(1, into: stageRange))
    }

    private func mux(videoURL: URL, audioURL: URL, outputURL: URL,
                      stageRange: ClosedRange<Double>, progress: @escaping (Double) -> Void) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)

        guard let sourceVideoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
            throw RenderError.writerFailed("rendered video has no video track")
        }
        let videoDuration = try await videoAsset.load(.duration)
        let compositionVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        try compositionVideoTrack?.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration),
                                                     of: sourceVideoTrack, at: .zero)

        if let sourceAudioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first {
            let audioDuration = try await audioAsset.load(.duration)
            let compositionAudioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            try compositionAudioTrack?.insertTimeRange(CMTimeRange(start: .zero, duration: audioDuration),
                                                        of: sourceAudioTrack, at: .zero)
        }

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw RenderError.writerFailed("could not create mux export session")
        }
        session.shouldOptimizeForNetworkUse = true

        try? FileManager.default.removeItem(at: outputURL)
        progress(ProgressMap.stage(0, into: stageRange))
        do {
            try await session.exportCompatible(to: outputURL, as: .mp4)
        } catch {
            // The export session can leave a partial/truncated file at `outputURL` if it
            // fails or is cancelled mid-write; a half-written final output is worse than no
            // output at all (a subsequent retry would otherwise silently "succeed" over a
            // corrupt file, or the caller might mistake its mere existence for success).
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        progress(ProgressMap.stage(1, into: stageRange))
    }

    // MARK: - Helpers

    private func makeTempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qreata-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func moveIntoPlace(from source: URL, to destination: URL) throws {
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: source, to: destination)
    }
}
