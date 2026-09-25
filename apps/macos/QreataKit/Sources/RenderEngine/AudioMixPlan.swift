import EditModel
import Foundation

/// Which source audio track an `AudioInsertion` pulls from.
public enum AudioTrackKind: Equatable {
    case screenAudio
    case mic
}

/// One `insertTimeRange`-shaped instruction: read `duration` seconds starting at
/// `fileStart` from `track`'s source file, and place it at output position `at` in the
/// mixed composition. Pure data — `AudioMixBuilderLive` is the thin layer that actually
/// applies these to an `AVMutableComposition`.
public struct AudioInsertion: Equatable {
    public let track: AudioTrackKind
    public let fileStart: Double
    public let duration: Double
    public let at: Double
    public let outputDuration: Double
    public let muted: Bool

    public init(track: AudioTrackKind, fileStart: Double, duration: Double, at: Double,
                outputDuration: Double? = nil, muted: Bool = false) {
        self.track = track
        self.fileStart = fileStart
        self.duration = duration
        self.at = at
        self.outputDuration = outputDuration ?? duration
        self.muted = muted
    }
}

/// Derives the audio mix plan from a `RenderPlan`'s per-segment file read ranges. Walks
/// `screenRanges` and `micRanges` in lockstep (both are indexed the same way `RenderPlan`
/// indexes edited segments) and, for each segment, emits up to one insertion per track,
/// each positioned independently against `plan.segmentDurations`.
public enum AudioMixPlanner {

    /// - Note: the output position (`at`) for segment *k* is always the sum of the true
    ///   edited durations of segments `0..<k` (`plan.segmentDurations`), **plus** — for
    ///   whichever track the insertion belongs to — that segment's own "missing head": the
    ///   amount a negative lead-in clamped off the *start* of this track's read range for
    ///   this segment (`plan.readRanges`' clamp can only ever eat from the head, never the
    ///   tail — see its doc comment — so `missingHead = trueDuration - rangeLength` is
    ///   exact whenever `rangeLength <= trueDuration`, covering both a partial head-clamp
    ///   and a fully-eaten range). Content that survives the clamp genuinely starts later
    ///   in the segment, so it must also start later in the output; but the *next*
    ///   segment's position must not inherit that shift — every segment's contribution to
    ///   the running total is always its full `trueDuration`, clamp or no clamp, which is
    ///   why the accumulator below advances by `trueDuration` unconditionally rather than
    ///   by whatever length actually got inserted. (A previous version derived the
    ///   accumulator from range *length*, which silently absorbed any head-clamp into every
    ///   later segment's position — a permanent, progressively-compounding desync.)
    public static func insertions(plan: RenderPlan, segments: [EditSegment]? = nil) -> [AudioInsertion] {
        var result: [AudioInsertion] = []
        var accumulatedEdited: Double = 0

        for index in plan.screenRanges.indices {
            let screenRange = plan.screenRanges[index]
            // Pre-chunk projects carry system audio inside the screen asset.  A modern
            // package can provide `.systemAudio` chunks instead; the exporter passes that
            // asset in under the same logical `.screenAudio` mix lane, so gain/mux rules
            // remain unchanged while source timing becomes track-specific.
            let systemAudioRange: SegmentReadRange?
            if index < plan.systemAudioRanges.count {
                systemAudioRange = plan.systemAudioRanges[index]
            } else if plan.usesLegacyEmbeddedScreenAudio {
                systemAudioRange = screenRange
            } else {
                // New screen chunks are physically video-only.  No sealed system-audio
                // chunks means a genuine audio outage/empty source, not legacy audio.
                systemAudioRange = nil
            }
            let micRange = index < plan.micRanges.count ? plan.micRanges[index] : nil
            // `segmentDurations` and `screenRanges` are both built from the same
            // `segments` array in `RenderPlan.init` (one `.map`, the other via
            // `readRanges`, itself a `.map` over the identical array), so their counts
            // always match exactly — no bounds guard needed here.
            let outputDuration = plan.segmentDurations[index]
            let segment = segments.flatMap { index < $0.count ? $0[index] : nil }
            let speed = segment.map { EditSegment.clampedSpeed($0.speed) } ?? 1
            let trueDuration = outputDuration * speed

            let screenLength = systemAudioRange.map { $0.fileEnd - $0.fileStart } ?? 0
            if let systemAudioRange, screenLength > 0 {
                let missingHead = max(0, trueDuration - screenLength) / speed
                result.append(AudioInsertion(track: .screenAudio, fileStart: systemAudioRange.fileStart,
                                              duration: screenLength, at: accumulatedEdited + missingHead,
                                              outputDuration: screenLength / speed, muted: segment?.muted ?? false))
            }

            if let micRange {
                let micLength = micRange.fileEnd - micRange.fileStart
                if micLength > 0 {
                    let missingHead = max(0, trueDuration - micLength) / speed
                    result.append(AudioInsertion(track: .mic, fileStart: micRange.fileStart,
                                                  duration: micLength, at: accumulatedEdited + missingHead,
                                                  outputDuration: micLength / speed, muted: segment?.muted ?? false))
                }
            }

            // Always the segment's true edited length — never the (possibly clamped)
            // range length — so a head-clamp on one segment never shifts any later one.
            accumulatedEdited += outputDuration
        }

        return result
    }
}
