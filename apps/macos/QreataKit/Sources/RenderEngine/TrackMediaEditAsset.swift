import AVFoundation
import EditModel

public enum TrackMediaEditAsset {
    public static func applying(_ edits: [TrackMediaEdit], role: MediaTrackRole,
                                to original: AVAsset?, projectURL: URL, duration: Double,
                                leadIn: Double = 0) async throws -> AVAsset? {
        let edits = edits.filter { $0.role == role }
        guard !edits.isEmpty else { return original }
        let composition = AVMutableComposition()
        let kind: AVMediaType = role == .screen ? .video : .audio
        let base = try original ?? (kind == .audio ? silentAsset(projectURL: projectURL, duration: duration + leadIn) : nil)
        if let base {
            for source in try await base.load(.tracks) {
                let range = try await source.load(.timeRange)
                guard range.duration.isNumeric, range.duration.seconds > 0,
                      let track = composition.addMutableTrack(withMediaType: source.mediaType,
                                    preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                try track.insertTimeRange(range, of: source, at: range.start)
                track.preferredTransform = try await source.load(.preferredTransform)
            }
        }
        guard let target = composition.tracks(withMediaType: kind).first
            ?? composition.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw RenderError.writerFailed("Could not create replacement track")
        }
        let end = CMTime(seconds: max(0, duration + leadIn), preferredTimescale: 60000)
        if CMTimeCompare(CMTimeRangeGetEnd(target.timeRange), end) < 0 {
            let start = CMTimeRangeGetEnd(target.timeRange)
            target.insertEmptyTimeRange(CMTimeRange(start: start, end: end))
        }
        for edit in edits {
            let start = max(0, edit.range.start + leadIn)
            let finish = min(duration + leadIn, edit.range.end + leadIn)
            guard finish > start else { continue }
            let destination = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 60000),
                duration: CMTime(seconds: finish - start, preferredTimescale: 60000))
            var sourceAsset: AVAsset?
            if let file = edit.relativeFile {
                sourceAsset = AVURLAsset(url: projectURL.appendingPathComponent(file))
            } else if edit.sourceStart != nil { sourceAsset = original }
            // Resolve and validate before removing anything from the working composition.
            let sourceTrack = try await sourceAsset?.loadTracks(withMediaType: kind).first
            if sourceAsset != nil && sourceTrack == nil { throw RenderError.writerFailed("Replacement media is missing") }
            if sourceAsset == nil, kind == .audio {
                sourceAsset = try silentAsset(projectURL: projectURL, duration: finish - start)
            }
            let replacementTrack = try await sourceAsset?.loadTracks(withMediaType: kind).first
            target.removeTimeRange(destination)
            target.insertEmptyTimeRange(destination)
            if let sourceAsset, let sourceTrack = replacementTrack {
                let offset = edit.sourceStart ?? 0
                let available = try await sourceAsset.load(.duration).seconds - offset
                guard available > 0 else { throw RenderError.writerFailed("Replacement media is empty") }
                let length = min(finish - start, available)
                let inserted = CMTimeRange(start: destination.start, duration: CMTime(seconds: length, preferredTimescale: 60000))
                target.removeTimeRange(inserted)
                try target.insertTimeRange(CMTimeRange(start: CMTime(seconds: offset, preferredTimescale: 60000),
                    duration: inserted.duration), of: sourceTrack, at: destination.start)
            }
        }
        return composition
    }
    /// Empty AVComposition tracks cannot be exported on macOS. Use real silent PCM
    /// samples, streamed in small buffers, so deleting the entire voice track is valid.
    private static func silentAsset(projectURL: URL, duration: Double) throws -> AVAsset {
        let frames = Int64((duration * 48000).rounded(.up))
        let directory = projectURL.appendingPathComponent("derived", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("silence-\(frames).caf")
        if !FileManager.default.fileExists(atPath: url.path) {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
            let temporary = directory.appendingPathComponent("silence-\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: temporary) }
            do {
            let file = try AVAudioFile(forWriting: temporary, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
            buffer.floatChannelData![0].initialize(repeating: 0, count: 4096)
            var remaining = frames
            while remaining > 0 {
                buffer.frameLength = AVAudioFrameCount(min(4096, remaining))
                try file.write(from: buffer)
                remaining -= Int64(buffer.frameLength)
            }
            }
            do { try FileManager.default.moveItem(at: temporary, to: url) }
            catch { if !FileManager.default.fileExists(atPath: url.path) { throw error } }
        }
        return AVURLAsset(url: url)
    }

}
