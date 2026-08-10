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

    public init(track: AudioTrackKind, fileStart: Double, duration: Double, at: Double) {
        self.track = track
        self.fileStart = fileStart
        self.duration = duration
        self.at = at
    }
}

/// Derives the audio mix plan from a `RenderPlan`'s per-segment file read ranges. Walks
/// `screenRanges` and `micRanges` in lockstep (both are indexed the same way `RenderPlan`
/// indexes edited segments) and, for each segment, emits up to one insertion per track at
/// the accumulated output position.
public enum AudioMixPlanner {

    /// - Note: the output position (`at`) for segment *k* is the sum of the edited
    ///   durations of segments `0..<k`. `RenderPlan` doesn't expose segment durations
    ///   directly, so this is derived from the *screen* range's length (`fileEnd -
    ///   fileStart`), which — because the screen track's lead-in only ever shifts the
    ///   range, never shrinks it, except when clamping to `>= 0` eats it entirely — is a
    ///   sound proxy for the segment's edited duration in the common case. When a
    ///   negative screen lead-in *does* clamp the screen range to empty, the mic range's
    ///   length (subject to the same clamp behavior, independently) is used instead; if
    ///   both are empty, the segment contributes nothing to the mix and no time advances
    ///   for it (there is nothing to derive a duration from — the same segment silently
    ///   contributes 0 to the output timeline it would in any case have been placed at).
    public static func insertions(plan: RenderPlan) -> [AudioInsertion] {
        var result: [AudioInsertion] = []
        var at: Double = 0

        for index in plan.screenRanges.indices {
            let screenRange = plan.screenRanges[index]
            let micRange = index < plan.micRanges.count ? plan.micRanges[index] : nil

            let screenLength = screenRange.fileEnd - screenRange.fileStart
            let micLength = micRange.map { $0.fileEnd - $0.fileStart } ?? 0

            if screenLength > 0 {
                result.append(AudioInsertion(track: .screenAudio, fileStart: screenRange.fileStart,
                                              duration: screenLength, at: at))
            }
            if let micRange, micLength > 0 {
                result.append(AudioInsertion(track: .mic, fileStart: micRange.fileStart,
                                              duration: micLength, at: at))
            }

            at += screenLength > 0 ? screenLength : micLength
        }

        return result
    }
}
