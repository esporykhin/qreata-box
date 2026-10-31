import EditModel
import Foundation

/// A local sidecar for the *edited* movie, independent of burned-in caption settings.
/// Source ranges can repeat or run out of source order: map inside each edit occurrence,
/// rather than looking up a source timestamp in the whole timeline.
public enum SubRipExporter {
    public enum Failure: Error, Equatable {
        case missingTranscript, unalignedTranscript, wordTimingsRequired
        case microphoneEdits, invalidTiming, noSpeech
    }

    private struct Cue {
        var start: Double
        var end: Double
        var text: String
    }

    public static func string(transcript: Transcript, state: EditState) throws -> String {
        guard transcript.timebase == MicTimebase.sessionMarker else { throw Failure.unalignedTranscript }
        let mix = AudioMixState.effective(state.audioMix)
        guard !mix.microphoneMuted, mix.microphoneGain > 0 else { throw Failure.noSpeech }
        var cues: [Cue] = []
        var offset = 0.0
        for edit in state.segments {
            try validate(start: edit.start, end: edit.end)
            let speed = EditSegment.clampedSpeed(edit.speed)
            let duration = edit.editedDuration
            _ = try milliseconds(offset + duration)
            defer { offset += duration }
            guard !edit.muted else { continue }
            // Replacement/silencing does not update transcript.json. Do not export stale
            // words or imply that refreshing the original microphone would fix them.
            if (state.trackMediaEdits ?? []).contains(where: {
                $0.role == .microphone && $0.range.start < edit.end && $0.range.end > edit.start
            }) { throw Failure.microphoneEdits }

            for segment in transcript.segments {
                try validate(start: segment.start, end: segment.end, allowPreroll: true)
                guard segment.start < edit.end, segment.end > edit.start else { continue }
                if let words = segment.words, !words.isEmpty {
                    var group: Cue?
                    var count = 0
                    for word in words.sorted(by: { $0.start < $1.start }) {
                        try validate(start: word.start, end: word.end, allowPreroll: true)
                        // Same boundary rule as transcript word editing. A word cut in
                        // half is assigned once; intentional repeated edits repeat it.
                        let middle = word.start + (word.end - word.start) / 2
                        guard middle >= edit.start, middle < edit.end else { continue }
                        let text = plainText(word.text)
                        guard !text.isEmpty else { continue }
                        let start = offset + (max(word.start, edit.start) - edit.start) / speed
                        let end = offset + (min(word.end, edit.end) - edit.start) / speed
                        if let current = group,
                           count >= 8 || end - current.start > 4 || start - current.end > 0.8
                            || current.text.count + text.count + 1 > 80 {
                            cues.append(current)
                            group = nil
                            count = 0
                        }
                        if var current = group {
                            current.end = max(current.end, end)
                            current.text += " " + text
                            group = current
                        } else {
                            group = Cue(start: start, end: end, text: text)
                        }
                        count += 1
                    }
                    if let group { cues.append(group) }
                } else {
                    let text = plainText(segment.text)
                    guard !text.isEmpty else { continue }
                    // Phrase-level timing cannot tell which words a cut removed.
                    guard segment.start >= edit.start, segment.end <= edit.end else {
                        throw Failure.wordTimingsRequired
                    }
                    cues.append(Cue(start: offset + (segment.start - edit.start) / speed,
                                    end: offset + (segment.end - edit.start) / speed, text: text))
                }
            }
        }

        cues = cues.enumerated().sorted {
            $0.element.start == $1.element.start ? $0.offset < $1.offset : $0.element.start < $1.element.start
        }.map(\.element)
        var distinct: [Cue] = []
        for cue in cues {
            if let last = distinct.last, try milliseconds(last.start) == milliseconds(cue.start) {
                distinct[distinct.count - 1] = Cue(start: last.start, end: max(last.end, cue.end),
                                                  text: last.text + " " + cue.text)
            } else {
                distinct.append(cue)
            }
        }
        cues = distinct
        var blocks: [String] = []
        for index in cues.indices {
            let cue = cues[index]
            // Recognizers sometimes overlap adjacent phrases. Sidecars use successive,
            // non-overlapping cues instead of flashing two captions simultaneously.
            let end = index + 1 < cues.count ? min(cue.end, cues[index + 1].start) : cue.end
            let startMS = try milliseconds(cue.start)
            let endMS = try milliseconds(end)
            guard endMS > startMS else { continue }
            blocks.append("\(blocks.count + 1)\n\(timestamp(startMS)) --> \(timestamp(endMS))\n\(escape(cue.text))")
        }
        guard !blocks.isEmpty else { throw Failure.noSpeech }
        return blocks.joined(separator: "\n\n") + "\n\n"
    }

    private static func validate(start: Double, end: Double, allowPreroll: Bool = false) throws {
        // A microphone may start before the session. Its migrated transcript can
        // legitimately begin below zero; retained word cues clip at the edit edge.
        guard start.isFinite, end.isFinite, (end - start).isFinite,
              (allowPreroll || start >= 0), end > start else {
            throw Failure.invalidTiming
        }
    }

    private static func milliseconds(_ seconds: Double) throws -> Int64 {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int64.max / 1000) - 1 else {
            throw Failure.invalidTiming
        }
        return Int64((seconds * 1000).rounded())
    }

    private static func timestamp(_ ms: Int64) -> String {
        func pad(_ value: Int64, _ count: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, count - text.count)) + text
        }
        return "\(pad(ms / 3_600_000, 2)):\(pad(ms / 60_000 % 60, 2)):\(pad(ms / 1000 % 60, 2)),\(pad(ms % 1000, 3))"
    }

    private static func plainText(_ text: String) -> String {
        // No blank lines/control characters can create another SRT block. Preserve
        // Unicode letters, combining marks and emoji, including their joiners.
        text.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : String($0) }
            .joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
