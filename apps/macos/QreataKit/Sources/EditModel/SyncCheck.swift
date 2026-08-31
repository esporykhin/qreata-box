import Foundation

/// One track's row in `qreata-smoke sync-check`'s report — pure math, no AVFoundation
/// dependency, so it can be unit-tested directly against fabricated manifests/durations
/// (the actual file-duration probing happens in `qreata-smoke`, which is the only part of
/// this feature that needs `AVAsset`).
public struct SyncCheckTrackRow: Equatable {
    public let name: String
    /// `nil` when the file is missing/unreadable (or the track isn't present in the
    /// manifest at all) — `qreata-smoke` renders this as "?" rather than treating it as 0s.
    public let fileDurationSeconds: Double?
    public let trackStartHostTime: Double?
    public let sessionStartHostTime: Double?
    /// `sessionStartHostTime - trackStartHostTime` — how much of this track's file plays
    /// out before session t=0. `nil` whenever either anchor is missing (older manifests,
    /// or a track that never started). Mirrors `PlayerController.leadIn`/`RenderPlan
    /// .TrackLeadIns.leadIn` — same formula, kept here as an independent, directly
    /// testable implementation for verification rather than importing `QreataApp`/
    /// `RenderEngine` from a diagnostic tool.
    public let leadIn: Double?
    /// The file-time range that maps to the session window `[0, manifest.durationSeconds]`
    /// — `[max(0, leadIn), max(0, leadIn) + durationSeconds]`. `nil` leadIn is treated as
    /// `0` (matches every other consumer's fallback for manifests without host-time
    /// anchors).
    public let mappedRangeStart: Double
    public let mappedRangeEnd: Double
    /// `true` when `mappedRangeEnd` exceeds the track's actual file duration — a
    /// GUARANTEED desync/freeze: the timeline expects content from this track past the
    /// point where the file actually ends (e.g. the camera started late and/or the file
    /// was cut short, so the last chunk of the recording has no camera content at all).
    /// `false` (not flagged) whenever the file duration is unknown — nothing to compare
    /// against.
    public let exceedsFileDuration: Bool

    public init(name: String, fileDurationSeconds: Double?, trackStartHostTime: Double?,
                sessionStartHostTime: Double?) {
        self.name = name
        self.fileDurationSeconds = fileDurationSeconds
        self.trackStartHostTime = trackStartHostTime
        self.sessionStartHostTime = sessionStartHostTime
        self.leadIn = SyncCheckTrackRow.leadIn(sessionStart: sessionStartHostTime, trackStart: trackStartHostTime)
        self.mappedRangeStart = 0 // overwritten below, once `durationSeconds` is known — see `SyncCheck.rows`
        self.mappedRangeEnd = 0
        self.exceedsFileDuration = false
    }

    fileprivate init(name: String, fileDurationSeconds: Double?, trackStartHostTime: Double?,
                      sessionStartHostTime: Double?, leadIn: Double?,
                      mappedRangeStart: Double, mappedRangeEnd: Double, exceedsFileDuration: Bool) {
        self.name = name
        self.fileDurationSeconds = fileDurationSeconds
        self.trackStartHostTime = trackStartHostTime
        self.sessionStartHostTime = sessionStartHostTime
        self.leadIn = leadIn
        self.mappedRangeStart = mappedRangeStart
        self.mappedRangeEnd = mappedRangeEnd
        self.exceedsFileDuration = exceedsFileDuration
    }

    fileprivate static func leadIn(sessionStart: Double?, trackStart: Double?) -> Double? {
        guard let sessionStart, let trackStart else { return nil }
        return sessionStart - trackStart
    }

    /// One human-readable line for this row — same shape `qreata-smoke sync-check` prints
    /// per track, factored out here so `RecordingSession.stop()` can log an identical
    /// verdict via `FileLog` without duplicating the formatting, and so the OK/DESYNC
    /// wording itself is unit-testable without going through the CLI.
    public var verdictLine: String {
        let leadInText = leadIn.map { String(format: "%+.3fs", $0) } ?? "n/a"
        let mappedText = String(format: "[%.3f, %.3f]s", mappedRangeStart, mappedRangeEnd)
        let durationText = fileDurationSeconds.map { String(format: "%.3fs", $0) } ?? "?"
        let verdict = exceedsFileDuration ? "DESYNC" : "OK"
        return "\(name): fileDuration=\(durationText) leadIn=\(leadInText) mappedRange=\(mappedText) \(verdict)"
    }
}

/// Validation row for the crash-safe chunk timeline. Unlike the legacy single-file
/// check, each sealed chunk is compared with its own declared session span.
public struct SyncCheckChunkRow: Equatable {
    public let role: MediaTrackRole
    public let relativePath: String
    public let sessionStart: Double
    public let sessionEnd: Double
    public let mediaDuration: Double
    public let fileReadable: Bool
    public let exceedsMediaDuration: Bool

    public init(role: MediaTrackRole, chunk: MediaChunkDescriptor, actualDuration: Double?) {
        self.role = role
        self.relativePath = chunk.relativePath
        self.sessionStart = chunk.sessionStart
        self.sessionEnd = chunk.sessionEnd
        self.mediaDuration = actualDuration ?? chunk.mediaDuration
        self.fileReadable = actualDuration != nil
        self.exceedsMediaDuration = actualDuration.map {
            $0 + SyncCheck.chunkTolerance < chunk.sessionEnd - chunk.sessionStart
        } ?? true
    }
}

/// Coverage of one modern role across the visible session. Per-file duration checks do
/// not detect a missing chunk between two otherwise valid files, so acceptance needs both.
public struct SyncCheckTrackCoverageRow: Equatable {
    public let role: MediaTrackRole
    public let firstStart: Double
    public let lastEnd: Double
    public let maximumGap: Double
    public let hasCoverageFailure: Bool
}

/// Builds `sync-check`'s per-track report rows from a project's manifest and each track's
/// actual (probed) file duration.
public enum SyncCheck {
    public static let chunkTolerance = 0.25

    public static func chunkRows(manifest: ProjectManifest,
                                 fileDurations: [String: Double?]) -> [SyncCheckChunkRow] {
        (manifest.mediaTracks ?? []).flatMap { track in
            track.chunks.filter { $0.state == .sealed }.map { chunk in
                SyncCheckChunkRow(role: track.role, chunk: chunk,
                                  actualDuration: fileDurations[chunk.relativePath].flatMap { $0 })
            }
        }
    }

    public static func trackCoverageRows(manifest: ProjectManifest,
                                         tolerance: Double = chunkTolerance) -> [SyncCheckTrackCoverageRow] {
        (manifest.mediaTracks ?? []).compactMap { track in
            let chunks = track.chunks.filter { $0.state == .sealed }.sorted { $0.sessionStart < $1.sessionStart }
            guard let first = chunks.first else { return nil }
            var coveredEnd = first.sessionEnd
            var maximumGap = 0.0
            for chunk in chunks.dropFirst() {
                maximumGap = max(maximumGap, chunk.sessionStart - coveredEnd)
                coveredEnd = max(coveredEnd, chunk.sessionEnd)
            }
            let failed = first.sessionStart > tolerance
                || coveredEnd + tolerance < manifest.durationSeconds
                || maximumGap > tolerance
            return SyncCheckTrackCoverageRow(role: track.role, firstStart: first.sessionStart,
                                             lastEnd: coveredEnd, maximumGap: maximumGap,
                                             hasCoverageFailure: failed)
        }
    }

    /// - Parameter fileDurations: actual on-disk duration (seconds) for each present
    ///   track file, keyed by the manifest's own filename (`"screen.mp4"`, `"camera.mp4"`,
    ///   `"mic.m4a"`) — `nil`/absent means unreadable or not probed.
    public static func rows(manifest: ProjectManifest, fileDurations: [String: Double?]) -> [SyncCheckTrackRow] {
        var result: [SyncCheckTrackRow] = []
        result.append(row(name: manifest.screenFile, startHostTime: manifest.screenStartHostTime,
                          manifest: manifest, fileDurations: fileDurations))
        if let cameraFile = manifest.cameraFile {
            result.append(row(name: cameraFile, startHostTime: manifest.cameraStartHostTime,
                              manifest: manifest, fileDurations: fileDurations))
        }
        if let micFile = manifest.micFile {
            result.append(row(name: micFile, startHostTime: manifest.micStartHostTime,
                              manifest: manifest, fileDurations: fileDurations))
        }
        return result
    }

    private static func row(name: String, startHostTime: Double?, manifest: ProjectManifest,
                            fileDurations: [String: Double?]) -> SyncCheckTrackRow {
        let leadIn = SyncCheckTrackRow.leadIn(sessionStart: manifest.sessionStartHostTime, trackStart: startHostTime)
        let mappedStart = max(0, leadIn ?? 0)
        let mappedEnd = mappedStart + manifest.durationSeconds
        let fileDuration = fileDurations[name].flatMap { $0 }
        let exceeds = fileDuration.map { mappedEnd > $0 } ?? false
        return SyncCheckTrackRow(name: name, fileDurationSeconds: fileDuration, trackStartHostTime: startHostTime,
                                 sessionStartHostTime: manifest.sessionStartHostTime, leadIn: leadIn,
                                 mappedRangeStart: mappedStart, mappedRangeEnd: mappedEnd,
                                 exceedsFileDuration: exceeds)
    }
}
