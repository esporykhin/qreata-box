import AVFoundation
import EditModel
import Foundation

/// Creates an AVFoundation source asset from either a v1 single file or a crash-safe
/// chunk timeline.  Chunks are inserted at their session positions, never concatenated:
/// a late-start/outage/missing sealed chunk remains a temporal hole for both export and preview.
///
/// The composition is intentionally built at the boundary between pure `TrackTimeResolver`
/// and AVFoundation.  All consumers therefore share one timeline policy while this file
/// remains only thin media I/O.
public enum MediaAssetBuilderLive {
    public static func build(projectURL: URL, manifest: ProjectManifest,
                             role: MediaTrackRole, legacyFile: String?) async throws -> AVAsset? {
        if manifest.hasChunkTimeline(for: role) {
            let resolver = TrackTimeResolver(manifest: manifest, role: role)
            return try await buildChunkComposition(projectURL: projectURL, resolver: resolver,
                                                   duration: max(manifest.durationSeconds, resolver.playableSessionEnd))
        }
        guard let legacyFile else { return nil }
        return AVURLAsset(url: projectURL.appendingPathComponent(legacyFile))
    }

    private static func buildChunkComposition(projectURL: URL, resolver: TrackTimeResolver,
                                              duration: Double) async throws -> AVMutableComposition {
        let composition = AVMutableComposition()
        let videoOutput = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        let audioOutput = composition.addMutableTrack(withMediaType: .audio,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)

        for range in resolver.mediaRanges(in: 0..<max(0, duration)) {
            let asset = AVURLAsset(url: projectURL.appendingPathComponent(range.chunk.relativePath))
            let requestedDuration = range.localEnd - range.localStart
            guard requestedDuration > 0 else { continue }
            let destination = CMTime(seconds: range.sessionStart, preferredTimescale: 600)

            // A sealed descriptor is journal truth, but an external disk cleaner can
            // still remove/truncate its file.  Keep the timeline gap instead of failing a
            // whole export: this mirrors recovery's "saved, but visibly incomplete" rule.
            if let video = try? await asset.loadTracks(withMediaType: .video).first,
               let range = try? await clampedRange(asset: asset, localStart: range.localStart,
                                                   requestedDuration: requestedDuration) {
                try? videoOutput?.insertTimeRange(range, of: video, at: destination)
            }
            if let audio = try? await asset.loadTracks(withMediaType: .audio).first,
               let range = try? await clampedRange(asset: asset, localStart: range.localStart,
                                                   requestedDuration: requestedDuration) {
                try? audioOutput?.insertTimeRange(range, of: audio, at: destination)
            }
        }
        return composition
    }

    private static func clampedRange(asset: AVURLAsset, localStart: Double,
                                     requestedDuration: Double) async throws -> CMTimeRange? {
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > localStart else { return nil }
        let usable = min(requestedDuration, duration - localStart)
        guard usable > 0 else { return nil }
        return CMTimeRange(start: CMTime(seconds: localStart, preferredTimescale: 600),
                           duration: CMTime(seconds: usable, preferredTimescale: 600))
    }
}
