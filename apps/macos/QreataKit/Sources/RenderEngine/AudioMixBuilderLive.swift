import AVFoundation
import EditModel
import Foundation

/// Applies an `AudioMixPlanner`-produced plan to a real `AVMutableComposition`. Thin by
/// design: all the positioning/skip logic already happened in `AudioMixPlan.swift`
/// (pure, tested) — this just does the `AVAsset`/`insertTimeRange` I/O, so it's excluded
/// from the coverage gate via its `Live` suffix.
///
/// - Note: `RenderEngine` doesn't depend on `Recorder` (where `FileLog` lives) and this
///   task didn't need to add that dependency just for a log line, so a missing audio
///   track in a source file is skipped silently here. Diagnostics for that case can be
///   added by the caller (`qreata-smoke` / `QreataApp`, which already depend on
///   `Recorder`) if it turns out to matter in practice.
public enum AudioMixBuilderLive {

    public struct Build {
        public let composition: AVMutableComposition
        public let audioMix: AVMutableAudioMix
    }

    public static func buildComposition(insertions: [AudioInsertion], screenURL: URL, micURL: URL?) async throws -> AVMutableComposition {
        try await buildComposition(insertions: insertions, screenAsset: AVURLAsset(url: screenURL),
                                   micAsset: micURL.map { AVURLAsset(url: $0) })
    }

    /// Asset-based form used for session-positioned chunk compositions.  The URL overload
    /// remains the v1 compatibility surface.
    public static func buildComposition(insertions: [AudioInsertion], screenAsset: AVAsset,
                                        micAsset: AVAsset?) async throws -> AVMutableComposition {
        try await build(insertions: insertions, screenAsset: screenAsset, micAsset: micAsset,
                        settings: AudioMixState()).composition
    }

    /// Builds both the timeline composition and its per-track volume automation. Keeping
    /// the parameters attached to the exact destination tracks avoids relying on track
    /// ordering later in `ExporterLive`.
    public static func build(insertions: [AudioInsertion], screenAsset: AVAsset,
                             micAsset: AVAsset?, settings: AudioMixState) async throws -> Build {
        let composition = AVMutableComposition()
        let screenTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        let micTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)

        let screenSourceTrack = try await firstAudioTrack(of: screenAsset)
        var micSourceTrack: AVAssetTrack?
        if let micAsset {
            micSourceTrack = try await firstAudioTrack(of: micAsset)
        }

        for insertion in insertions {
            let sourceTrack: AVAssetTrack?
            let destinationTrack: AVMutableCompositionTrack?
            switch insertion.track {
            case .screenAudio:
                sourceTrack = screenSourceTrack
                destinationTrack = screenTrack
            case .mic:
                sourceTrack = micSourceTrack
                destinationTrack = micTrack
            }

            guard let sourceTrack, let destinationTrack else { continue }

            let range = CMTimeRange(start: CMTime(seconds: insertion.fileStart, preferredTimescale: 600),
                                     duration: CMTime(seconds: insertion.duration, preferredTimescale: 600))
            let at = CMTime(seconds: insertion.at, preferredTimescale: 600)
            try destinationTrack.insertTimeRange(range, of: sourceTrack, at: at)
            if abs(insertion.outputDuration - insertion.duration) > 0.000_001 {
                destinationTrack.scaleTimeRange(CMTimeRange(start: at, duration: range.duration),
                                                toDuration: CMTime(seconds: insertion.outputDuration, preferredTimescale: 600))
            }
        }

        let effective = AudioMixState.effective(settings)
        let screenParameters = volumeParameters(track: screenTrack,
                                                 volume: effective.systemMuted ? 0 : Float(effective.systemGain))
        let micParameters = volumeParameters(track: micTrack,
                                              volume: effective.microphoneMuted ? 0 : Float(effective.microphoneGain))
        let audioMix = AVMutableAudioMix()
        for (kind, parameter) in [(AudioTrackKind.screenAudio, screenParameters), (.mic, micParameters)] {
            guard let parameter else { continue }
            let normalVolume: Float = kind == .screenAudio
                ? (effective.systemMuted ? 0 : Float(effective.systemGain))
                : (effective.microphoneMuted ? 0 : Float(effective.microphoneGain))
            for insertion in insertions where insertion.track == kind && insertion.muted {
                parameter.setVolume(0, at: CMTime(seconds: insertion.at, preferredTimescale: 600))
                parameter.setVolume(normalVolume, at: CMTime(seconds: insertion.at + insertion.outputDuration,
                                                              preferredTimescale: 600))
            }
        }
        audioMix.inputParameters = [screenParameters, micParameters].compactMap { $0 }
        return Build(composition: composition, audioMix: audioMix)
    }

    private static func volumeParameters(track: AVMutableCompositionTrack?,
                                         volume: Float) -> AVMutableAudioMixInputParameters? {
        guard let track else { return nil }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.setVolume(volume, at: .zero)
        return parameters
    }

    private static func firstAudioTrack(of asset: AVAsset) async throws -> AVAssetTrack? {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        return tracks.first
    }
}
