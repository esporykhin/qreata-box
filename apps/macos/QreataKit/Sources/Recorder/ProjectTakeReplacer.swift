import EditModel
import Foundation

/// Validation failures specific to Replace Take.  Media/package compatibility failures
/// are deliberately reported by `ProjectClipAppendError`, because Replace Take uses the
/// same modern-package contract as Add Clip.
public enum ProjectTakeReplaceError: Error, Equatable {
    /// The selected source range must be non-empty and contained by one visible segment.
    /// Crossing an existing cut needs an explicit user decision about which takes to
    /// replace, rather than silently joining unrelated edited clips.
    case replacementMustBeInsideOneEditSegment
    case replacementSegmentMissing(String)
    case replacementTakeTooShort
}

/// The committed result of a non-destructive take replacement.
///
/// `appendedClip` is intentionally exposed: once the new microphone take has been
/// transcribed, pass it to `AppendedClipTranscription`.  Transcript entries remain in
/// source/session time; the replacement edit segment makes the new words appear at the
/// old segment's edited position while old words are naturally excluded with that segment.
public struct ReplacedProjectTake: Equatable {
    public let appendedClip: AppendedProjectClip
    public let replacedSegmentID: String
    public let replacedSessionRange: TimeRange

    public init(appendedClip: AppendedProjectClip, replacedSegmentID: String,
                replacedSessionRange: TimeRange) {
        self.appendedClip = appendedClip
        self.replacedSegmentID = replacedSegmentID
        self.replacedSessionRange = replacedSessionRange
    }
}

/// Replaces one visible take without rewriting its original media.
///
/// The completed source package is copied below `target/takes` and appended to the raw
/// chunk timeline.  In the same sidecar/manifest transaction, its new source range takes
/// the selected edit segment's place in `EditState.segments`.  This is what keeps camera,
/// screen, microphone, system audio, cursor and transcript on their native session clocks:
/// all recorded bytes stay append-only; only the edited order changes.  If validation or
/// any pre-commit write fails, the original target edit state and source package survive.
public struct ProjectTakeReplacer {
    private let store: ProjectStore
    private let appender: ProjectClipAppender

    public init(store: ProjectStore = ProjectStore(), appender: ProjectClipAppender = ProjectClipAppender()) {
        self.store = store
        self.appender = appender
    }

    @discardableResult
    public func replace(sourceProjectURL: URL, to targetProjectURL: URL,
                        replacingSegmentID segmentID: String) async throws -> URL {
        try await replaceDetails(sourceProjectURL: sourceProjectURL, to: targetProjectURL,
                                 replacingSegmentID: segmentID).appendedClip.projectURL
    }

    @discardableResult
    public func replace(sourceProjectURL: URL, to targetProjectURL: URL,
                        replacingSessionRange range: TimeRange) async throws -> URL {
        try await replaceDetails(sourceProjectURL: sourceProjectURL, to: targetProjectURL,
                                 replacingSessionRange: range).appendedClip.projectURL
    }

    /// Replaces one whole existing visible edit segment. Its id is retained so timeline
    /// selection and undo/history clients do not lose their stable handle.
    @discardableResult
    public func replaceDetails(sourceProjectURL: URL, to targetProjectURL: URL,
                               replacingSegmentID segmentID: String) async throws -> ReplacedProjectTake {
        let state = try store.loadEditState(from: targetProjectURL)
        guard let selected = state.segments.first(where: { $0.id == segmentID }) else {
            throw ProjectTakeReplaceError.replacementSegmentMissing(segmentID)
        }
        return try await replace(sourceProjectURL: sourceProjectURL, to: targetProjectURL,
                                 selected: selected, range: TimeRange(start: selected.start, end: selected.end))
    }

    /// Range-based entry point for the selection UI. A middle selection splits its current
    /// segment into prefix/replacement/suffix in edited order, all without rewriting raw
    /// source media. Selections crossing an existing cut are rejected deliberately.
    @discardableResult
    public func replaceDetails(sourceProjectURL: URL, to targetProjectURL: URL,
                               replacingSessionRange range: TimeRange) async throws -> ReplacedProjectTake {
        let state = try store.loadEditState(from: targetProjectURL)
        guard range.start.isFinite, range.end.isFinite, range.end > range.start,
              let selected = state.segments.first(where: {
                  range.start >= $0.start && range.end <= $0.end
              }) else { throw ProjectTakeReplaceError.replacementMustBeInsideOneEditSegment }
        return try await replace(sourceProjectURL: sourceProjectURL, to: targetProjectURL,
                                 selected: selected, range: range)
    }

    /// Record a new screen take while keeping the original sound and edited order.
    public func replaceVideoOnly(sourceProjectURL: URL, to targetProjectURL: URL,
                                 range: TimeRange) async throws -> URL {
        let result = try await appender.appendDetails(sourceProjectURL: sourceProjectURL, to: targetProjectURL,
            editStateTransform: { state, offset, duration in
                guard range.end > range.start, duration >= range.end - range.start,
                      state.segments.contains(where: { $0.start <= range.start && $0.end >= range.end }) else {
                    throw ProjectTakeReplaceError.replacementTakeTooShort
                }
                var next = state
                next.trackMediaEdits = (next.trackMediaEdits ?? []) + [
                    TrackMediaEdit(role: .screen, range: range, sourceStart: offset)]
                next.screenFreezeRanges = (next.screenFreezeRanges ?? []).flatMap { frozen -> [TimeRange] in
                    guard frozen.start < range.end && frozen.end > range.start else { return [frozen] }
                    var remaining: [TimeRange] = []
                    if frozen.start < range.start { remaining.append(TimeRange(start: frozen.start, end: range.start)) }
                    if frozen.end > range.end { remaining.append(TimeRange(start: range.end, end: frozen.end)) }
                    return remaining
                }
                return next
            })
        return result.projectURL
    }

    private func replace(sourceProjectURL: URL, to targetProjectURL: URL,
                         selected: EditSegment, range: TimeRange) async throws -> ReplacedProjectTake {
        // At a leading boundary the replacement inherits the existing stable id. In a
        // middle/end replacement the prefix keeps it and the replacement gets its own id,
        // matching `SegmentOperations.split`'s established identity policy.
        let replacementID = range.start == selected.start ? selected.id : "replace-\(UUID().uuidString.lowercased())"
        let replacement = try await appender.appendDetails(
            sourceProjectURL: sourceProjectURL,
            to: targetProjectURL,
            editStateTransform: { state, sourceOffset, sourceDuration in
                guard sourceDuration.isFinite, sourceDuration > 0 else {
                    throw ProjectClipAppendError.invalidSourceDuration
                }
                let selectedDuration = range.end - range.start
                guard sourceDuration >= selectedDuration else {
                    throw ProjectTakeReplaceError.replacementTakeTooShort
                }
                guard let index = state.segments.firstIndex(where: {
                    $0.id == selected.id && $0.start == selected.start && $0.end == selected.end
                }) else {
                    throw ProjectTakeReplaceError.replacementSegmentMissing(selected.id)
                }
                var next = state
                next.segments.replaceSubrange(index...index, with: splicedSegments(
                    selected: selected, range: range, replacementID: replacementID,
                    sourceOffset: sourceOffset, sourceDuration: selectedDuration
                ))
                next.updatedAt = ISO8601DateFormatter().string(from: Date())
                return next
            })
        return ReplacedProjectTake(appendedClip: replacement, replacedSegmentID: replacementID,
                                   replacedSessionRange: range)
    }

    private func splicedSegments(selected: EditSegment, range: TimeRange, replacementID: String,
                                 sourceOffset: Double, sourceDuration: Double) -> [EditSegment] {
        var output: [EditSegment] = []
        if range.start > selected.start {
            output.append(EditSegment(id: selected.id, start: selected.start, end: range.start))
        }
        output.append(EditSegment(id: replacementID, start: sourceOffset, end: sourceOffset + sourceDuration))
        if range.end < selected.end {
            output.append(EditSegment(id: "segment-\(UUID().uuidString.lowercased())",
                                      start: range.end, end: selected.end))
        }
        return output
    }
}
