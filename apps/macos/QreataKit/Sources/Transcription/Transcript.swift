import Foundation

/// One recognized word, in the same **session time** seconds as its owning
/// `TranscriptSegment`. Optional on `TranscriptSegment` — engines/projects that predate
/// word-level timing simply have `words == nil`, and old `transcript.json` files without
/// a `"words"` key decode fine (missing key → `nil` is `Codable`'s default behavior for
/// an `Optional` property, no custom decoder needed).
public struct TranscriptWord: Codable, Equatable {
    public let start: Double
    public let end: Double
    public let text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// One recognized chunk of speech, in **session time** seconds (see the timebase canon
/// in `QreataApp/PlayerController.swift`) — the mic track's own file time, shifted by
/// `micLeadIn` so it lines up with `EditState`'s segments/playhead. `start`/`end` are
/// seconds from session t=0, not the mic file's own t=0.
public struct TranscriptSegment: Codable, Equatable {
    public let start: Double
    public let end: Double
    public let text: String
    /// Per-word timings within this segment, session time, in reading order — `nil` when
    /// the engine run that produced this segment didn't request word timestamps (older
    /// transcripts). See `TranscriptWord`.
    public let words: [TranscriptWord]?

    public init(start: Double, end: Double, text: String, words: [TranscriptWord]? = nil) {
        self.start = start
        self.end = end
        self.text = text
        self.words = words
    }
}

/// A full transcript of one project's mic track: session-time segments plus the locale
/// they were recognized in. Persisted as `transcript.json` inside the `.qreataproj`
/// bundle (`Recorder.ProjectStore`).
public struct Transcript: Codable, Equatable {
    public let locale: String
    public let segments: [TranscriptSegment]
    public let createdAt: String
    /// `"session"` (see `MicTimebase.sessionMarker`) once `segments`/`words` have been
    /// shifted from mic-file time to session time; `nil` for a legacy transcript written
    /// before this marker existed, whose times are still raw mic-file time and need one
    /// shift-and-resave before use (`TranscriptionViewModel.start()` does this on load).
    public let timebase: String?

    public init(locale: String, segments: [TranscriptSegment], createdAt: String, timebase: String? = nil) {
        self.locale = locale
        self.segments = segments
        self.createdAt = createdAt
        self.timebase = timebase
    }
}

/// Seam over the on-device speech engine so `TranscriptionViewModel` can be exercised
/// with a fake in tests, without touching AVFoundation/Speech. `locale` is a BCP-47 tag
/// (e.g. `"ru-RU"`); `progress` reports fraction-complete in `[0, 1]` best-effort — an
/// implementation that can't report intermediate progress may call it just once with `1`
/// at the end.
public protocol TranscriptionEngine {
    func transcribe(audioURL: URL, locale: String, progress: @escaping (Double) -> Void) async throws -> Transcript
}
