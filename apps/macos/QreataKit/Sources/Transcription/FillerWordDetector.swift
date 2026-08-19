import EditModel
import Foundation

public enum FillerWordConfidence: String, Codable, Equatable {
    case high
    case review
}

/// A possible filler word tied to an ASR segment. `range` is the whole segment because
/// the current transcript format has no word-level timestamps.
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

/// Finds Russian filler words without trying to infer word-level timing from a segment.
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
    }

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
        return matches.map {
            candidate(for: $0, segmentIndex: index, range: range, automatic: automatic)
        }
    }

    private func isAutomaticSegment(matches: [Match], tokenCount: Int, range: TimeRange) -> Bool {
        matches.allSatisfy(\.kind.isHesitation)
            && matches.reduce(0) { $0 + $1.tokenCount } == tokenCount
            && range.duration <= configuration.maximumAutomaticSegmentDuration
    }

    private func candidate(for match: Match, segmentIndex: Int, range: TimeRange,
                           automatic: Bool) -> FillerWordCandidate {
        let confidence: FillerWordConfidence = match.kind.isHesitation && automatic ? .high : .review
        return FillerWordCandidate(
            segmentIndex: segmentIndex,
            range: range,
            matchedText: match.text,
            confidence: confidence,
            reason: reason(for: match, confidence: confidence)
        )
    }

    /// Splitting on every non-letter (rather than substring matching) prevents matches
    /// inside ordinary words such as "этаж", "типаж", and "кабы".
    private func tokenize(_ text: String) -> [String] {
        let locale = Locale(identifier: "ru_RU")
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
            } else if let match = singleTokenMatch(tokens[index]) {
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
        guard ["как бы", "в общем", "это самое", "так сказать", "по сути"].contains(phrase) else {
            return nil
        }
        return Match(text: phrase, kind: .contextualPhrase, tokenCount: 2)
    }

    private func singleTokenMatch(_ token: String) -> Match? {
        if isHesitation(token) {
            return Match(text: token, kind: .hesitation, tokenCount: 1)
        }
        guard ["ну", "типа", "вот", "короче", "собственно", "значит"].contains(token) else {
            return nil
        }
        return Match(text: token, kind: .contextualWord, tokenCount: 1)
    }

    private func isHesitation(_ token: String) -> Bool {
        let letters = token.filter { $0 != "-" }
        guard !letters.isEmpty else { return false }
        return isRepeated(letters, character: "э", minimumCount: 1)
            || ["эм", "эмм"].contains(letters)
            || isRepeated(letters, character: "м", minimumCount: 2)
    }

    private func isRepeated(_ text: String, character: Character, minimumCount: Int) -> Bool {
        text.count >= minimumCount && text.allSatisfy { $0 == character }
    }

    private func reason(for match: Match, confidence: FillerWordConfidence) -> String {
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
