import Foundation

/// One recognized chunk of speech, in **session time** seconds (see the timebase canon
/// in `QreataApp/PlayerController.swift`) — the mic track's own file time, shifted by
/// `micLeadIn` so it lines up with `EditState`'s segments/playhead. `start`/`end` are
/// seconds from session t=0, not the mic file's own t=0.
public struct TranscriptSegment: Codable, Equatable {
    public let start: Double
    public let end: Double
    public let text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// A full transcript of one project's mic track: session-time segments plus the locale
/// they were recognized in. Persisted as `transcript.json` inside the `.qreataproj`
/// bundle (`Recorder.ProjectStore`).
public struct Transcript: Codable, Equatable {
    public let locale: String
    public let segments: [TranscriptSegment]
    public let createdAt: String

    public init(locale: String, segments: [TranscriptSegment], createdAt: String) {
        self.locale = locale
        self.segments = segments
        self.createdAt = createdAt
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
