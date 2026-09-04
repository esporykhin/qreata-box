import Foundation

/// A short, word-timed caption window shared by editor preview and export.
public struct CaptionCue: Equatable {
    public let words: [String]
    public let activeWordIndex: Int?

    public init(words: [String], activeWordIndex: Int?) {
        self.words = words
        self.activeWordIndex = activeWordIndex
    }

    public var text: String { words.joined(separator: " ") }
    public var cacheKey: String { "\(activeWordIndex ?? -1)|\(text)" }

    /// Shows at most `wordsPerCue` words and advances the window with the speech.
    public static func at(_ time: Double, in transcript: Transcript,
                          wordsPerCue: Int = 4) -> CaptionCue? {
        guard let segment = transcript.segments.first(where: { $0.start <= time && time <= $0.end }) else {
            return nil
        }
        let timedWords = segment.words ?? []
        guard !timedWords.isEmpty else {
            let fallback = segment.text.split(whereSeparator: \Character.isWhitespace)
                .prefix(max(1, wordsPerCue)).map(String.init)
            return fallback.isEmpty ? nil : CaptionCue(words: fallback, activeWordIndex: nil)
        }
        guard time >= timedWords[0].start - 0.08,
              time <= timedWords[timedWords.count - 1].end + 0.12 else { return nil }

        let globalIndex = timedWords.lastIndex(where: { $0.start <= time }) ?? 0
        let chunkSize = max(1, wordsPerCue)
        let chunkStart = (globalIndex / chunkSize) * chunkSize
        let chunkEnd = min(timedWords.count, chunkStart + chunkSize)
        let words = timedWords[chunkStart..<chunkEnd].map {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        return CaptionCue(words: words,
                          activeWordIndex: min(globalIndex - chunkStart, words.count - 1))
    }
}
