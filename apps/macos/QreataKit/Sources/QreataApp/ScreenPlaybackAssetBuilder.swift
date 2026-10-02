import AVFoundation
import EditModel
import RenderEngine
import Foundation

struct ScreenPlaybackAsset {
    let asset: AVAsset
    let leadIn: Double
}

enum ScreenPlaybackAssetBuilder {
    static func build(projectURL: URL, manifest: ProjectManifest,
                      freezeRanges: [TimeRange] = [], trackEdits: [TrackMediaEdit] = []) async throws -> ScreenPlaybackAsset {
        let playback = try await buildOriginal(projectURL: projectURL, manifest: manifest)
        let replaced = try await TrackMediaEditAsset.applying(trackEdits, role: .screen, to: playback.asset,
            projectURL: projectURL, duration: manifest.durationSeconds, leadIn: playback.leadIn) ?? playback.asset
        let asset = try await ScreenFreezeAsset.applying(freezeRanges, to: replaced,
                                                        leadIn: playback.leadIn, fps: manifest.fps)
        return ScreenPlaybackAsset(asset: asset, leadIn: playback.leadIn)
    }

    private static func buildOriginal(projectURL: URL, manifest: ProjectManifest) async throws -> ScreenPlaybackAsset {
        // Chunked recordings are already expressed in session time.  Build one virtual
        // asset by placing every sealed piece at its declared session position; do not
        // append files end-to-end, because that would erase late-start/outage gaps and make the
        // preview disagree with export.  The resolver deliberately omits open chunks
        // after a crash until the recovery flow has sealed/salvaged them.
        let chunkResolver = TrackTimeResolver(manifest: manifest, role: .screen)
        if manifest.hasChunkTimeline(for: .screen) {
            let asset = try await buildChunkComposition(projectURL: projectURL, resolver: chunkResolver,
                                                        systemAudioResolver: manifest.hasChunkTimeline(for: .systemAudio)
                                                            ? TrackTimeResolver(manifest: manifest, role: .systemAudio)
                                                            : nil,
                                                        duration: max(manifest.durationSeconds,
                                                                      chunkResolver.playableSessionEnd), manifest: manifest)
            return ScreenPlaybackAsset(asset: asset, leadIn: 0)
        }

        let primaryURL = projectURL.appendingPathComponent(manifest.screenFile)
        let primaryAsset = AVURLAsset(url: primaryURL)
        let primaryDuration = try await primaryAsset.load(.duration)
        let leadIn = ScreenLeadInRecovery.leadIn(manifest: manifest,
                                                primaryDuration: primaryDuration.seconds)
        let continuations = manifest.screenContinuations ?? []
        guard !continuations.isEmpty else {
            return ScreenPlaybackAsset(asset: primaryAsset, leadIn: leadIn)
        }

        let composition = AVMutableComposition()
        let videoOutput = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        let audioOutput = composition.addMutableTrack(withMediaType: .audio,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        var insertionTime = CMTime.zero
        let urls = [primaryURL] + continuations.map { projectURL.appendingPathComponent($0.file) }

        for url in urls {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            if let video = try await asset.loadTracks(withMediaType: .video).first {
                let range = try await video.load(.timeRange)
                try videoOutput?.insertTimeRange(range, of: video, at: insertionTime)
            }
            if let audio = try await asset.loadTracks(withMediaType: .audio).first {
                let range = try await audio.load(.timeRange)
                try audioOutput?.insertTimeRange(range, of: audio, at: insertionTime)
            }
            insertionTime = CMTimeAdd(insertionTime, duration)
        }

        return ScreenPlaybackAsset(asset: composition, leadIn: leadIn)
    }

    private static func buildChunkComposition(projectURL: URL, resolver: TrackTimeResolver,
                                              systemAudioResolver: TrackTimeResolver?,
                                              duration: Double, manifest: ProjectManifest) async throws -> AVMutableComposition {
        let composition = AVMutableComposition()
        let videoOutput = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        let audioOutput = composition.addMutableTrack(withMediaType: .audio,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        let end = max(0, duration)
        if let shared = try await MediaAssetBuilderLive.build(projectURL: projectURL, manifest: manifest,
                                                              role: .screen, legacyFile: manifest.screenFile),
           let track = try await shared.loadTracks(withMediaType: .video).first {
            try videoOutput?.insertTimeRange(try await track.load(.timeRange), of: track, at: .zero)
        }

        for range in resolver.mediaRanges(in: 0..<end) {
            let asset = AVURLAsset(url: projectURL.appendingPathComponent(range.chunk.relativePath))
            let sourceRange = CMTimeRange(start: CMTime(seconds: range.localStart, preferredTimescale: 600),
                                          duration: CMTime(seconds: range.localEnd - range.localStart,
                                                           preferredTimescale: 600))
            let destination = CMTime(seconds: range.sessionStart, preferredTimescale: 600)
            // Keep an unavailable/truncated sealed chunk as an explicit composition gap;
            // opening the rest of a recovered take is more useful than failing the editor.
            // Pre-separate-track chunks carried system audio in the screen MP4. Modern
            // chunks are video-only, and their `.m4a` timeline is inserted below instead.
            if systemAudioResolver == nil,
               let audio = try? await asset.loadTracks(withMediaType: .audio).first {
                try? audioOutput?.insertTimeRange(sourceRange, of: audio, at: destination)
            }
        }

        if let systemAudioResolver {
            for range in systemAudioResolver.mediaRanges(in: 0..<end) {
                let asset = AVURLAsset(url: projectURL.appendingPathComponent(range.chunk.relativePath))
                let sourceRange = CMTimeRange(start: CMTime(seconds: range.localStart, preferredTimescale: 600),
                                              duration: CMTime(seconds: range.localEnd - range.localStart,
                                                               preferredTimescale: 600))
                let destination = CMTime(seconds: range.sessionStart, preferredTimescale: 600)
                if let audio = try? await asset.loadTracks(withMediaType: .audio).first {
                    try? audioOutput?.insertTimeRange(sourceRange, of: audio, at: destination)
                }
            }
        }
        return composition
    }
}
