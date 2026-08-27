import AVFoundation
import EditModel
import Foundation

struct ScreenPlaybackAsset {
    let asset: AVAsset
    let leadIn: Double
}

enum ScreenPlaybackAssetBuilder {
    static func build(projectURL: URL, manifest: ProjectManifest) async throws -> ScreenPlaybackAsset {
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
                                                                      chunkResolver.playableSessionEnd))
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
                                              duration: Double) async throws -> AVMutableComposition {
        let composition = AVMutableComposition()
        let videoOutput = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        let audioOutput = composition.addMutableTrack(withMediaType: .audio,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        let end = max(0, duration)

        for range in resolver.mediaRanges(in: 0..<end) {
            let asset = AVURLAsset(url: projectURL.appendingPathComponent(range.chunk.relativePath))
            let sourceRange = CMTimeRange(start: CMTime(seconds: range.localStart, preferredTimescale: 600),
                                          duration: CMTime(seconds: range.localEnd - range.localStart,
                                                           preferredTimescale: 600))
            let destination = CMTime(seconds: range.sessionStart, preferredTimescale: 600)
            // Keep an unavailable/truncated sealed chunk as an explicit composition gap;
            // opening the rest of a recovered take is more useful than failing the editor.
            if let video = try? await asset.loadTracks(withMediaType: .video).first {
                try? videoOutput?.insertTimeRange(sourceRange, of: video, at: destination)
            }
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
