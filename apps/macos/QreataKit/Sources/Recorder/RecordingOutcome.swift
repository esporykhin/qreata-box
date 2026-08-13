import Foundation

/// What happened to a single track when `RecordingSession.stop()` finalized it. `.partial`
/// is distinct from `.failed`: it means the track's `stop()` call itself succeeded and left
/// a usable file, but the track flagged a non-fatal degradation (`TrackRecorder
/// .recordingWarning`, e.g. `ScreenTrackRecorderLive` surfacing that ScreenCaptureKit's
/// stream died mid-recording). `.failed` means there is no usable file for this track at
/// all — `stop()` itself threw, or timed out.
///
/// This distinction is the fix for the real incident that motivated this type: a 15-minute
/// recording where the screen stream died at ~380s but camera/mic ran the full 15.6 minutes.
/// The old code let ANY thrown error from a track's `stop()` — including "stream died but the
/// file is still valid" — collapse the whole recording into a hard failure and skip opening
/// the editor, even though 90% of the footage was intact on disk.
public enum TrackOutcome: Equatable {
    case success
    case partial(reason: String)
    case failed(reason: String)

    /// Whether this track's file is worth keeping/showing to the user — true for both
    /// `.success` and `.partial`, since `.partial` still means a usable file exists.
    public var isUsable: Bool {
        switch self {
        case .success, .partial: return true
        case .failed: return false
        }
    }
}

/// One track's stop outcome, identified by its canonical filename (`"screen.mp4"`,
/// `"camera.mp4"`, `"mic.m4a"`) so aggregation/messaging can refer to it by name.
public struct TrackStopResult: Equatable {
    public let name: String
    public let outcome: TrackOutcome

    public init(name: String, outcome: TrackOutcome) {
        self.name = name
        self.outcome = outcome
    }
}

/// The overall verdict `RecordingSession.stop()` reaches once every track has been stopped.
public enum RecordingStopVerdict: Equatable {
    /// Every track produced usable media with no degradation to report.
    case success
    /// At least one track is usable, but at least one is not (or is usable-with-a-warning) —
    /// the project should still be written and the editor should still open, with the
    /// listed tracks' issues surfaced to the user instead of a hard failure.
    case partial(failedTracks: [String], succeededTracks: [String])
    /// NOTHING usable was captured — this is the only case that should still surface as an
    /// outright failure to the user.
    case totalFailure(reason: String)
}

/// Pure aggregation: turns each track's individual stop outcome into one overall verdict
/// (and, for `.partial`, a Russian message describing what happened) with no I/O and no
/// dependency on `RecordingSession`/AVFoundation/ScreenCaptureKit — exercised directly by
/// `RecordingOutcomeTests` against the real incident's numbers.
public enum RecordingOutcomeAggregator {
    /// A track counts toward `succeededTracks` whenever its outcome `isUsable` (this
    /// deliberately folds `.partial` in with `.success` — a track that produced a usable but
    /// incomplete file is still "succeeded" for the purposes of "is there anything to open in
    /// the editor", even though its warning is still worth surfacing).
    public static func verdict(for results: [TrackStopResult]) -> RecordingStopVerdict {
        let succeeded = results.filter { $0.outcome.isUsable }.map(\.name)
        let failed = results.filter { !$0.outcome.isUsable }.map(\.name)

        guard !failed.isEmpty else { return .success }

        guard !succeeded.isEmpty else {
            let reason = results
                .compactMap { result -> String? in
                    guard case .failed(let why) = result.outcome else { return nil }
                    return "\(result.name): \(why)"
                }
                .joined(separator: "; ")
            return .totalFailure(reason: reason.isEmpty ? "no usable tracks" : reason)
        }

        return .partial(failedTracks: failed, succeededTracks: succeeded)
    }

    /// Human-readable (Russian) summary for a `.partial` verdict — `nil` for `.success`/
    /// `.totalFailure` (the latter is surfaced as a thrown `RecordingError` instead, the
    /// former needs no message at all). `fileDurations` mirrors `RecordingSession
    /// .logSyncCheckVerdict`'s own probe results (outer `nil` = never probed, inner `nil` =
    /// probe failed/no duration) so the message can name how far a degraded track actually
    /// got, when known.
    public static func warningMessage(for verdict: RecordingStopVerdict,
                                      fileDurations: [String: Double?] = [:]) -> String? {
        guard case .partial(let failedTracks, let succeededTracks) = verdict else { return nil }

        let failedDescriptions = failedTracks.map { name -> String in
            let label = trackLabel(for: name)
            if let duration = fileDurations[name] ?? nil, duration > 0 {
                return "\(label) записался только до \(formatDuration(duration)) — запись прервалась."
            }
            return "\(label): запись прервалась."
        }
        // Individual per-track sentences (not a joined noun list) so gender agreement
        // ("Камера записанА" vs "Экран записаН") never has to be computed generically.
        let succeededDescriptions = succeededTracks.map(recordedFullySentence(for:))

        return (failedDescriptions + succeededDescriptions)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func trackLabel(for fileName: String) -> String {
        switch fileName {
        case "screen.mp4": return "Экран"
        case "camera.mp4": return "Камера"
        case "mic.m4a": return "Звук"
        default: return fileName
        }
    }

    private static func recordedFullySentence(for fileName: String) -> String {
        switch fileName {
        case "screen.mp4": return "Экран записан целиком."
        case "camera.mp4": return "Камера записана целиком."
        case "mic.m4a": return "Звук записан целиком."
        default: return "\(fileName) записан(а) целиком."
        }
    }

    private static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Whether `ScreenTrackRecorderLive.handleStreamDeathMidRecording()` should make another
/// restart attempt. Extracted as its own pure type (rather than an inline `Bool` check) so
/// the "ONE automatic restart, never more" contract is unit-testable directly — the rest of
/// `handleStreamDeathMidRecording()` needs a real `SCStream`/`AVAssetWriter` to exercise, but
/// this decision doesn't.
public enum ScreenRestartDecision: Equatable {
    /// No restart has been made yet for this recording — attempt one.
    case attempt
    /// A restart was already attempted (successfully or not) — the "ONE automatic restart"
    /// budget is spent; give up and let the track stay partial from here.
    case giveUp
}

public enum ScreenRestartPolicy {
    /// `hasAttemptedRestart` mirrors `ScreenTrackRecorderLive`'s own `_hasAttemptedRestart`
    /// flag, which is set to `true` the moment a restart is attempted — before it's known to
    /// succeed or fail — so a second stream death (whether the first restart worked for a
    /// while and then died again, or failed outright) always lands on `.giveUp`.
    public static func decide(hasAttemptedRestart: Bool) -> ScreenRestartDecision {
        hasAttemptedRestart ? .giveUp : .attempt
    }
}
