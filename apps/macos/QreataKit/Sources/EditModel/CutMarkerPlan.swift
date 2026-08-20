import Foundation

/// One cut point on the edited timeline: the edited-time position where removed source
/// material used to be, and how many seconds were removed there. Covers three kinds of
/// cut — a leading trim (before the first segment's `start`), a gap between two
/// consecutive segments, and a trailing trim (after the last segment's `end`, vs
/// `sourceDuration`) — uniformly, since all three are "source time span with no edited
/// representation."
public struct CutMarker: Equatable {
    public let editedTime: Double
    public let removedSeconds: Double

    public init(editedTime: Double, removedSeconds: Double) {
        self.editedTime = editedTime
        self.removedSeconds = removedSeconds
    }
}

/// Pure derivation of cut markers from the current segment list — no SwiftUI dependency,
/// fully unit-testable and covered by EditModel's coverage gate. The segment/zoom-region
/// track view (`SegmentLane`) draws a small "−N,Nс" pill at each returned marker.
public enum CutMarkerPlan {
    /// Below this many seconds, a "gap" is treated as floating-point noise rather than a
    /// real cut — segment boundaries computed via repeated edited/source-time round-trips
    /// can end up a few `Double` ULPs apart even with no actual cut there.
    private static let minRemovedSeconds: Double = 0.001

    /// Derives every marker: a leading-trim marker at edited time 0 if `segments.first`
    /// doesn't start at source time 0, one marker per positive gap between consecutive
    /// segments (at the edited-time position where that gap sits), and a trailing-trim
    /// marker at the edited end if the last segment doesn't reach `sourceDuration`. Markers
    /// are returned in edited-timeline order. An empty `segments` returns no markers (there
    /// is no edited timeline to place them on).
    public static func markers(segments: [EditSegment], sourceDuration: Double) -> [CutMarker] {
        guard let first = segments.first else { return [] }

        var result: [CutMarker] = []

        let leadingTrim = first.start
        if leadingTrim > minRemovedSeconds {
            result.append(CutMarker(editedTime: 0, removedSeconds: leadingTrim))
        }

        var editedCursor: Double = 0
        for (index, segment) in segments.enumerated() {
            editedCursor += segment.end - segment.start
            guard index < segments.count - 1 else { continue }
            let next = segments[index + 1]
            let gap = next.start - segment.end
            if gap > minRemovedSeconds {
                result.append(CutMarker(editedTime: editedCursor, removedSeconds: gap))
            }
        }

        if let last = segments.last {
            let trailingTrim = sourceDuration - last.end
            if trailingTrim > minRemovedSeconds {
                result.append(CutMarker(editedTime: editedCursor, removedSeconds: trailingTrim))
            }
        }

        return result
    }

    /// Formats removed seconds as the ru-locale pill label — one decimal, comma separator,
    /// a leading minus sign (U+2212, not a hyphen) — e.g. `1.5` → `"−1,5с"`.
    public static func label(removedSeconds: Double) -> String {
        let formatted = String(format: "%.1f", removedSeconds).replacingOccurrences(of: ".", with: ",")
        return "\u{2212}\(formatted)с"
    }
}
