import AVFoundation
import EditModel

/// Replaces screen pictures in source time, keeping every audio track and timestamp.
/// Both the editor and exporter use this composition, including filmstrip thumbnails.
public enum ScreenFreezeAsset {
    public static func applying(_ ranges: [TimeRange], to asset: AVAsset,
                                leadIn: Double = 0, fps: Int = 30) async throws -> AVAsset {
        guard !ranges.isEmpty else { return asset }
        let composition = AVMutableComposition()
        let duration = try await asset.load(.duration)
        for source in try await asset.load(.tracks) {
            let range = try await source.load(.timeRange)
            guard range.duration.isNumeric, range.duration.seconds > 0 else { continue }
            guard let target = composition.addMutableTrack(withMediaType: source.mediaType,
                    preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try target.insertTimeRange(range, of: source, at: range.start)
            target.preferredTransform = try await source.load(.preferredTransform)
        }
        guard let video = composition.tracks(withMediaType: .video).first else { return asset }
        let originals = video.segments ?? []
        var merged: [TimeRange] = []
        for range in ranges.sorted(by: { $0.start < $1.start }) {
            let start = max(0, range.start + leadIn)
            let end = min(duration.seconds, range.end + leadIn)
            guard start.isFinite, end.isFinite, end > start else { continue }
            if let last = merged.last, start <= last.end {
                merged[merged.count - 1].end = max(last.end, end)
            } else { merged.append(TimeRange(start: start, end: end)) }
        }
        for range in merged {
            let sampleTime = max(0, range.start - 1 / Double(max(1, fps)))
            guard let segment = originals.last(where: {
                !$0.isEmpty && $0.timeMapping.target.start.seconds <= sampleTime
            }) ?? originals.first(where: { !$0.isEmpty }), let url = segment.sourceURL else { continue }
            let mapping = segment.timeMapping
            let source = AVURLAsset(url: url)
            guard let track = try await source.loadTracks(withMediaType: .video).first else { continue }
            let ratio = mapping.source.duration.seconds / mapping.target.duration.seconds
            let local = mapping.source.start.seconds + max(0, sampleTime - mapping.target.start.seconds) * ratio
            let frameDuration = min(1 / Double(max(1, fps)), mapping.source.duration.seconds)
            let frameStart = max(mapping.source.start.seconds,
                min(local, CMTimeRangeGetEnd(mapping.source).seconds - frameDuration))
            let frame = CMTimeRange(start: CMTime(seconds: frameStart, preferredTimescale: 60000),
                duration: CMTime(seconds: frameDuration, preferredTimescale: 60000))
            let target = CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 60000),
                duration: CMTime(seconds: range.end - range.start, preferredTimescale: 60000))
            video.removeTimeRange(target)
            try video.insertTimeRange(frame, of: track, at: target.start)
            video.scaleTimeRange(CMTimeRange(start: target.start, duration: frame.duration), toDuration: target.duration)
        }
        return composition
    }
}
