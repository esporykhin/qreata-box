import EditModel
import Foundation

public enum FillerWordConfidence: String, Codable, Equatable {
    case high
    case review
}

/// A possible filler word tied to an ASR segment, using word timestamps when available.
public struct FillerWordCandidate: Codable, Equatable {
    public let segmentIndex: Int
    public let range: TimeRange
    public let matchedText: String
    public let confidence: FillerWordConfidence
    public let reason: String

    public init(
        segmentIndex: Int,
        range: TimeRange,
        matchedText: String,
        confidence: FillerWordConfidence,
        reason: String
    ) {
        self.segmentIndex = segmentIndex
        self.range = range
        self.matchedText = matchedText
        self.confidence = confidence
        self.reason = reason
    }
}

public struct FillerWordAnalysis: Codable, Equatable {
    public let candidates: [FillerWordCandidate]
    /// Ranges which are conservative enough to remove without a separate review step.
    public let deletionRanges: [TimeRange]

    public init(candidates: [FillerWordCandidate], deletionRanges: [TimeRange]) {
        self.candidates = candidates
        self.deletionRanges = deletionRanges
    }
}

/// Finds Russian and English filler words using exact tokens and available word timings.
/// Only unambiguous vocal hesitations in a short, otherwise-empty segment are automatic.
public struct FillerWordDetector {
    public struct Configuration: Equatable {
        public var padding: Double
        public var mergeGap: Double
        public var maximumAutomaticSegmentDuration: Double
        public var maximumDeletionDuration: Double

        public init(
            padding: Double = 0.06,
            mergeGap: Double = 0.12,
            maximumAutomaticSegmentDuration: Double = 1.5,
            maximumDeletionDuration: Double = 2.0
        ) {
            self.padding = Self.nonNegativeFinite(padding)
            self.mergeGap = Self.nonNegativeFinite(mergeGap)
            self.maximumAutomaticSegmentDuration = Self.nonNegativeFinite(maximumAutomaticSegmentDuration)
            self.maximumDeletionDuration = Self.nonNegativeFinite(maximumDeletionDuration)
        }

        private static func nonNegativeFinite(_ value: Double) -> Double {
            value.isFinite ? max(0, value) : 0
        }

        fileprivate var sanitized: Configuration {
            Configuration(
                padding: padding,
                mergeGap: mergeGap,
                maximumAutomaticSegmentDuration: maximumAutomaticSegmentDuration,
                maximumDeletionDuration: maximumDeletionDuration
            )
        }
    }

    private enum MatchKind {
        case hesitation
        case contextualWord
        case contextualPhrase

        var isHesitation: Bool {
            self == .hesitation
        }
    }

    private struct Match {
        let text: String
        let kind: MatchKind
        let tokenCount: Int
        /// Index into the segment's `tokenize(segment.text)` output where this match
        /// starts — used to look up the corresponding `TranscriptWord`s for a
        /// word-accurate range (see `wordAccurateRange`). Meaningless once matches are
        /// merged/reordered, so kept private to this file.
        let startTokenIndex: Int
    }

    /// Padding added on each side of a word-accurate candidate range (word timestamps
    /// tend to be tight around the phoneme, not the natural pause either side of it) —
    /// deliberately smaller than `Configuration.padding`, which additionally pads the
    /// *automatic deletion* range built from a `.high`-confidence candidate.
    private static let wordPadding: Double = 0.04

    private let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration.sanitized
    }

    public func analyze(_ segments: [TranscriptSegment], duration: Double) -> FillerWordAnalysis {
        guard duration.isFinite, duration > 0 else {
            return FillerWordAnalysis(candidates: [], deletionRanges: [])
        }

        let detectedCandidates = segments.enumerated().flatMap { index, segment in
            candidates(in: segment, index: index, recordingDuration: duration)
        }
        let ranges = detectedCandidates.compactMap { automaticRange(for: $0, recordingDuration: duration) }
        return FillerWordAnalysis(candidates: detectedCandidates, deletionRanges: merge(ranges))
    }

    private func candidates(
        in segment: TranscriptSegment,
        index: Int,
        recordingDuration: Double
    ) -> [FillerWordCandidate] {
        guard let range = validRange(for: segment, recordingDuration: recordingDuration) else {
            return []
        }

        let tokens = tokenize(segment.text)
        let matches = matches(in: tokens)
        guard !matches.isEmpty else { return [] }

        let automatic = isAutomaticSegment(matches: matches, tokenCount: tokens.count, range: range)
        // Word timings only line up with `tokens` when the engine produced exactly one
        // word per whitespace-split token in `segment.text` (the normal case) — a count
        // mismatch (older transcripts, or a re-tokenization quirk) falls back to the
        // whole-segment `range` for every match in this segment instead of guessing.
        let words = segment.words?.count == tokens.count ? segment.words : nil
        return matches.map {
            candidate(for: $0, segmentIndex: index, segmentRange: range, words: words,
                     recordingDuration: recordingDuration, automatic: automatic)
        }
    }

    private func isAutomaticSegment(matches: [Match], tokenCount: Int, range: TimeRange) -> Bool {
        matches.allSatisfy(\.kind.isHesitation)
            && matches.reduce(0) { $0 + $1.tokenCount } == tokenCount
            && range.duration <= configuration.maximumAutomaticSegmentDuration
    }

    private func candidate(for match: Match, segmentIndex: Int, segmentRange: TimeRange,
                           words: [TranscriptWord]?, recordingDuration: Double,
                           automatic: Bool) -> FillerWordCandidate {
        let confidence: FillerWordConfidence = match.kind.isHesitation && automatic ? .high : .review
        let range = wordAccurateRange(match: match, words: words, recordingDuration: recordingDuration)
            ?? segmentRange
        return FillerWordCandidate(
            segmentIndex: segmentIndex,
            range: range,
            matchedText: match.text,
            confidence: confidence,
            reason: reason(for: match, confidence: confidence)
        )
    }

    /// The matched word(s)' own `[start, end]` (unioned, for a multi-token phrase match)
    /// padded by `wordPadding` on each side and clamped into `0...recordingDuration` —
    /// `nil` when `words` is `nil` (no word timings for this segment) or the match's
    /// token span runs past `words`' bounds (shouldn't happen once the caller has
    /// already checked `words.count == tokens.count`, but guarded regardless).
    private func wordAccurateRange(match: Match, words: [TranscriptWord]?,
                                   recordingDuration: Double) -> TimeRange? {
        guard let words, match.startTokenIndex >= 0,
              match.startTokenIndex + match.tokenCount <= words.count else { return nil }
        let matchedWords = words[match.startTokenIndex..<(match.startTokenIndex + match.tokenCount)]
        guard let first = matchedWords.first, let last = matchedWords.last else { return nil }
        let start = max(0, first.start - Self.wordPadding)
        let end = min(recordingDuration, last.end + Self.wordPadding)
        guard start < end else { return nil }
        return TimeRange(start: start, end: end)
    }

    /// Splitting on every non-letter (rather than substring matching) prevents matches
    /// inside ordinary words such as "этаж", "типаж", and "кабы".
    private func tokenize(_ text: String) -> [String] {
        let locale = Locale(identifier: "en_US_POSIX")
        let normalized = text.lowercased(with: locale).map { character in
            character.isLetter || character == "-" ? character : " "
        }
        return String(normalized).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private func matches(in tokens: [String]) -> [Match] {
        var result: [Match] = []
        var index = 0
        while index < tokens.count {
            if let phrase = contextualPhrase(at: index, in: tokens) {
                result.append(phrase)
                index += phrase.tokenCount
            } else if let match = singleTokenMatch(tokens[index], at: index) {
                result.append(match)
                index += 1
            } else {
                index += 1
            }
        }
        return result
    }

    private func contextualPhrase(at index: Int, in tokens: [String]) -> Match? {
        guard index + 1 < tokens.count else { return nil }
        let phrase = "\(tokens[index]) \(tokens[index + 1])"
        guard ["как бы", "в общем", "это самое", "так сказать", "по сути",
               "you know", "i mean", "sort of", "kind of"].contains(phrase) else {
            return nil
        }
        return Match(text: phrase, kind: .contextualPhrase, tokenCount: 2, startTokenIndex: index)
    }

    private func singleTokenMatch(_ token: String, at index: Int) -> Match? {
        if isHesitation(token) {
            return Match(text: token, kind: .hesitation, tokenCount: 1, startTokenIndex: index)
        }
        guard ["ну", "типа", "вот", "короче", "собственно", "значит",
               "like", "well", "actually", "basically", "literally", "so"].contains(token) else {
            return nil
        }
        return Match(text: token, kind: .contextualWord, tokenCount: 1, startTokenIndex: index)
    }

    private func isHesitation(_ token: String) -> Bool {
        let letters = token.filter { $0 != "-" }
        guard !letters.isEmpty else { return false }
        return isRepeated(letters, character: "э", minimumCount: 1)
            || ["эм", "эмм"].contains(letters)
            || isRepeated(letters, character: "м", minimumCount: 2)
            || isEnglishHesitation(letters)
    }

    private func isEnglishHesitation(_ token: String) -> Bool {
        // Only um/uh and their elongated spellings. Never substring-match normal words.
        guard token.first == "u" else { return false }
        let tail = String(token.drop(while: { $0 == "u" }))
        return isRepeated(tail, character: "m", minimumCount: 1)
            || isRepeated(tail, character: "h", minimumCount: 1)
    }

    private func isRepeated(_ text: String, character: Character, minimumCount: Int) -> Bool {
        text.count >= minimumCount && text.allSatisfy { $0 == character }
    }

    private func reason(for match: Match, confidence: FillerWordConfidence) -> String {
        if match.text.unicodeScalars.allSatisfy({ $0.value < 128 }) {
            if match.kind.isHesitation {
                return confidence == .high
                    ? "This short segment contains only a vocal hesitation"
                    : "A vocal hesitation was found inside a spoken segment; review before removing"
            }
            return "“\(match.text)” may carry meaning in this sentence; review before removing"
        }
        guard !match.kind.isHesitation else { return hesitationReason(confidence) }
        let subject = match.kind == .contextualWord ? "Слово" : "Выражение"
        return "\(subject) «\(match.text)» может быть смысловой частью фразы и требует проверки"
    }

    private func hesitationReason(_ confidence: FillerWordConfidence) -> String {
        confidence == .high
            ? "Короткий сегмент целиком состоит из вокальной паузы"
            : "Вокальная пауза найдена внутри сегмента с грубыми временными границами"
    }

    private func validRange(for segment: TranscriptSegment, recordingDuration: Double) -> TimeRange? {
        guard segment.start.isFinite, segment.end.isFinite else { return nil }
        let start = min(max(0, segment.start), recordingDuration)
        let end = min(max(0, segment.end), recordingDuration)
        guard start < end else { return nil }
        return TimeRange(start: start, end: end)
    }

    private func automaticRange(
        for candidate: FillerWordCandidate,
        recordingDuration: Double
    ) -> TimeRange? {
        guard candidate.confidence == .high else { return nil }
        let start = max(0, candidate.range.start - configuration.padding)
        let end = min(recordingDuration, candidate.range.end + configuration.padding)
        guard start < end, end - start <= configuration.maximumDeletionDuration else { return nil }
        return TimeRange(start: start, end: end)
    }

    private func merge(_ ranges: [TimeRange]) -> [TimeRange] {
        ranges.sorted { $0.start < $1.start }.reduce(into: []) { result, range in
            guard let previous = result.last else {
                result.append(range)
                return
            }

            let combinedEnd = max(previous.end, range.end)
            if canMerge(range, with: previous, combinedEnd: combinedEnd) {
                result[result.count - 1] = TimeRange(start: previous.start, end: combinedEnd)
            } else if range.start >= previous.end {
                result.append(range)
            }
        }
    }

    private func canMerge(_ range: TimeRange, with previous: TimeRange, combinedEnd: Double) -> Bool {
        range.start <= previous.end + configuration.mergeGap
            && combinedEnd - previous.start <= configuration.maximumDeletionDuration
    }
}

private extension TimeRange {
    var duration: Double {
        end - start
    }
}
