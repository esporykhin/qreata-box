import Foundation

/// Pure math for mapping a session-time playback position onto one recorded track's own
/// file time, clamped to that track's actual (probed) content duration.
///
/// Exists because of a confirmed bug: a track's content can legitimately run out before
/// the edited timeline does (the camera stops capturing early, is desynced from the
/// screen track, etc. — `qreata-smoke sync-check`/`SyncCheck` flags this as a per-track
/// "DESYNC" whenever the timeline's mapped range exceeds the file's own duration). When
/// that happens and `PlayerController` still seeks to/past the file's own end and calls
/// `playImmediately(atRate:)` unconditionally, `AVPlayer`'s default `actionAtItemEnd`
/// (`.pause`) auto-pauses that player within about a second, with no distinguishing signal
/// — `rate` silently drops to 0 exactly as it would for a genuine stall, which is
/// indistinguishable from a bug by reading diagnostics alone (confirmed via an isolated
/// `AVPlayer` + `AVPlayerItemVideoOutput` repro against a real recorded file: the freeze
/// position landed exactly on the file's own probed duration). `PlayerController` uses
/// this type to detect that case AHEAD of seeking so it can hold the track's last frame
/// deliberately (seek to `duration`, do not call `play`) instead of relying on that
/// incidental `AVPlayer` behavior.
public enum TrackPlaybackClamp {
    public struct Target: Equatable, Sendable {
        /// The file time to seek this track to — always `>= 0`, and `<= duration` when
        /// `duration` is known.
        public let fileTime: Double
        /// `true` when the desired session position maps past the end of this track's own
        /// content — the caller should seek to `fileTime` (the track's last available
        /// instant) and hold it there rather than start/resume playback.
        public let exhausted: Bool

        public init(fileTime: Double, exhausted: Bool) {
            self.fileTime = fileTime
            self.exhausted = exhausted
        }
    }

    /// - Parameters:
    ///   - sessionSource: the session-time position being synced to (same value fed to
    ///     `syncCamera`/`syncMic`/`seekThenPlay`).
    ///   - leadIn: this track's own lead-in (`PlayerController.leadIn`) — may be negative.
    ///   - duration: this track's actual file duration in seconds, or `nil` when unknown
    ///     (not yet probed, or probing failed) — matches every other consumer's fallback:
    ///     an unknown duration is treated as "not exhausted", preserving old (pre-fix)
    ///     behavior rather than guessing.
    public static func target(sessionSource: Double, leadIn: Double, duration: Double?) -> Target {
        let fileTime = max(0, sessionSource + leadIn)
        guard let duration, duration.isFinite, duration >= 0 else {
            return Target(fileTime: fileTime, exhausted: false)
        }
        if fileTime >= duration {
            return Target(fileTime: duration, exhausted: true)
        }
        return Target(fileTime: fileTime, exhausted: false)
    }
}
