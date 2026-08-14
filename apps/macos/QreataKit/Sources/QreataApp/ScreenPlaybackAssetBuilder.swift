import AVFoundation
import EditModel
import Foundation

struct ScreenPlaybackAsset {
    let asset: AVAsset
    let leadIn: Double
}

enum ScreenPlaybackAssetBuilder {
    static func build(projectURL: URL, manifest: ProjectManifest) async throws -> ScreenPlaybackAsset {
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
}
