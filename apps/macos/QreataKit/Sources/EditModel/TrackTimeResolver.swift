import Foundation

/// A media lane stored in a recording package.  The roles deliberately describe source
/// media rather than UI concepts, so package readers can add a new role without changing
/// the timeline contract for the existing ones.
public enum MediaTrackRole: String, Codable, CaseIterable, Hashable, Sendable {
    case screen
    case camera
    case microphone
    case systemAudio
}

/// Whether a chunk can safely be consumed after an interrupted recording.
///
/// Only `.sealed` chunks enter playback/export.  A writer may leave an `.open` chunk on
/// disk when the process is killed; recovery can inspect or salvage it later, but it must
/// never be guessed as valid media by the editor.
public enum MediaChunkState: String, Codable, Equatable, Sendable {
    case open
    case sealed
    case discarded
}

/// One independently playable piece of a source track.  Times are in the recording's
/// *session* clock (which omits intentional user pauses).  A gap therefore represents a
/// late source start, outage, or missing chunk — never a pause that the session model has
/// already removed.  `relativePath` is package-relative by design.
public struct MediaChunkDescriptor: Codable, Equatable, Sendable {
    public var relativePath: String
    public var sequence: Int
    public var sessionStart: Double
    public var sessionEnd: Double
    public var mediaDuration: Double
    public var state: MediaChunkState

    public init(relativePath: String, sequence: Int, sessionStart: Double, sessionEnd: Double,
                mediaDuration: Double, state: MediaChunkState) {
        self.relativePath = relativePath
        self.sequence = sequence
        self.sessionStart = sessionStart
        self.sessionEnd = sessionEnd
        self.mediaDuration = mediaDuration
        self.state = state
    }
}

/// A stable JSON representation of one generic media track.  This is an array rather
/// than a Swift dictionary keyed by `MediaTrackRole`: dictionary Codable output for an
/// enum key is implementation-sensitive (and can become an alternating key/value array),
/// whereas this shape is explicit, inspectable, and forward-compatible on disk.
public struct MediaTrackDescriptor: Codable, Equatable, Sendable {
    public var role: MediaTrackRole
    public var chunks: [MediaChunkDescriptor]

    public init(role: MediaTrackRole, chunks: [MediaChunkDescriptor]) {
        self.role = role
        self.chunks = chunks
    }
}

/// A read from one chunk, mapped without changing the recording's session clock.
public struct MediaChunkReadRange: Equatable, Sendable {
    public let chunk: MediaChunkDescriptor
    public let sessionStart: Double
    public let sessionEnd: Double
    public let localStart: Double
    public let localEnd: Double

    public init(chunk: MediaChunkDescriptor, sessionStart: Double, sessionEnd: Double,
                localStart: Double, localEnd: Double) {
        self.chunk = chunk
        self.sessionStart = sessionStart
        self.sessionEnd = sessionEnd
        self.localStart = localStart
        self.localEnd = localEnd
    }
}

/// The complete answer for a requested source interval.  `.gap` is a first-class result:
/// it preserves a pause, a late-starting track, or a missing/corrupt chunk for callers to
/// render as silence / held screen frame instead of shifting later content earlier.
public enum TrackTimelineSlice: Equatable, Sendable {
    case media(MediaChunkReadRange)
    case gap(sessionStart: Double, sessionEnd: Double)

    public var sessionStart: Double {
        switch self {
        case .media(let range): return range.sessionStart
        case .gap(let start, _): return start
        }
    }

    public var sessionEnd: Double {
        switch self {
        case .media(let range): return range.sessionEnd
        case .gap(_, let end): return end
        }
    }
}

/// Resolves session-time positions and cuts to independently sealed media chunks.
///
/// This is intentionally pure.  Both the interactive player and exporter use the same
/// mapping rather than each concatenating files in its own (and usually gap-destroying)
/// way.  A descriptor whose declared session span exceeds its sealed media duration only
/// covers the playable prefix; the remainder is explicitly returned as a gap.
public struct TrackTimeResolver: Sendable {
    private let chunks: [MediaChunkDescriptor]

    public init(chunks: [MediaChunkDescriptor]) {
        // Sequence breaks ties deterministically.  For a malformed overlap the first
        // writer wins; preserving a known sealed file is safer than blending two sources.
        self.chunks = chunks
            .filter { descriptor in
                descriptor.state == .sealed &&
                    descriptor.sessionStart.isFinite && descriptor.sessionEnd.isFinite &&
                    descriptor.mediaDuration.isFinite && descriptor.sessionEnd > descriptor.sessionStart &&
                    descriptor.mediaDuration > 0
            }
            .sorted {
                if $0.sessionStart != $1.sessionStart { return $0.sessionStart < $1.sessionStart }
                return $0.sequence < $1.sequence
            }
    }

    public init(manifest: ProjectManifest, role: MediaTrackRole) {
        self.init(chunks: manifest.mediaChunks(for: role))
    }

    /// Sealed, valid chunks in deterministic timeline order.
    public var sealedChunks: [MediaChunkDescriptor] { chunks }

    /// End of the actually playable topology, useful when a recovered manifest has not
    /// yet had its top-level `durationSeconds` checkpointed after the last sealed chunk.
    public var playableSessionEnd: Double {
        chunks.map(coveredEnd).max() ?? 0
    }

    /// Maps one session instant to chunk-local media time.  `nil` means a real timeline
/// gap, not a request to clamp into the preceding/following chunk.
    public func localTime(forSessionTime sessionTime: Double) -> (chunk: MediaChunkDescriptor, localTime: Double)? {
        guard sessionTime.isFinite else { return nil }
        guard let chunk = chunks.first(where: { coveredEnd(of: $0) > sessionTime && $0.sessionStart <= sessionTime }) else {
            return nil
        }
        return (chunk, min(chunk.mediaDuration, max(0, sessionTime - chunk.sessionStart)))
    }

    /// Resolves a half-open session range.  The returned slices exactly cover the input
    /// range, in order, including gaps.  A half-open range prevents a cut boundary from
    /// accidentally duplicating the final sample of one chunk in the next chunk.
    public func slices(in sessionRange: Range<Double>) -> [TrackTimelineSlice] {
        guard sessionRange.lowerBound.isFinite, sessionRange.upperBound.isFinite,
              sessionRange.upperBound > sessionRange.lowerBound else { return [] }

        var cursor = sessionRange.lowerBound
        var result: [TrackTimelineSlice] = []

        while cursor < sessionRange.upperBound {
            let candidate = chunks.first { coveredEnd(of: $0) > cursor && $0.sessionStart <= cursor }
                ?? chunks.first { $0.sessionStart > cursor }

            guard let chunk = candidate else {
                appendGap(to: &result, start: cursor, end: sessionRange.upperBound)
                break
            }

            if chunk.sessionStart > cursor {
                let gapEnd = min(sessionRange.upperBound, chunk.sessionStart)
                appendGap(to: &result, start: cursor, end: gapEnd)
                cursor = gapEnd
                continue
            }

            let end = min(sessionRange.upperBound, coveredEnd(of: chunk))
            guard end > cursor else {
                // Defensive escape hatch for malformed input; normal filtering/sorting
                // makes this unreachable, but timeline resolution must never spin.
                appendGap(to: &result, start: cursor, end: sessionRange.upperBound)
                break
            }
            let localStart = max(0, cursor - chunk.sessionStart)
            let localEnd = min(chunk.mediaDuration, end - chunk.sessionStart)
            result.append(.media(MediaChunkReadRange(chunk: chunk, sessionStart: cursor, sessionEnd: end,
                                                       localStart: localStart, localEnd: localEnd)))
            cursor = end
        }
        return result
    }

    /// A convenience for consumers that only need actual inserts (for example an
    /// `AVMutableComposition`) but still want the same no-gap-collapse mapping.
    public func mediaRanges(in sessionRange: Range<Double>) -> [MediaChunkReadRange] {
        slices(in: sessionRange).compactMap {
            guard case .media(let range) = $0 else { return nil }
            return range
        }
    }

    private func coveredEnd(of chunk: MediaChunkDescriptor) -> Double {
        min(chunk.sessionEnd, chunk.sessionStart + chunk.mediaDuration)
    }

    private func appendGap(to result: inout [TrackTimelineSlice], start: Double, end: Double) {
        guard end > start else { return }
        if case .gap(let previousStart, let previousEnd)? = result.last, previousEnd == start {
            result[result.count - 1] = .gap(sessionStart: previousStart, sessionEnd: end)
        } else {
            result.append(.gap(sessionStart: start, sessionEnd: end))
        }
    }
}
