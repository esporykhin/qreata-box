import EditModel
import Foundation

/// Failures that leave the source take untouched and the target project's current edit
/// playable.  Append deliberately accepts only the rolling/chunk package format: guessing
/// timestamps for a legacy monolithic project could silently desynchronise its media.
public enum ProjectClipAppendError: Error, Equatable {
    case sameProject
    case targetNeedsChunkTimeline
    case sourceNeedsChunkTimeline
    case incompatibleFormat
    case invalidSourceDuration
    case missingCursor(URL)
    case corruptCursor(URL)
}

/// Immutable description of a committed appended take.  The copied package remains in
/// the target project so post-processing (notably speech-to-text) never has to race the
/// best-effort deletion of the standalone source package.
public struct AppendedProjectClip: Equatable {
    public let projectURL: URL
    public let takeProjectURL: URL
    public let sessionOffset: Double

    public init(projectURL: URL, takeProjectURL: URL, sessionOffset: Double) {
        self.projectURL = projectURL
        self.takeProjectURL = takeProjectURL
        self.sessionOffset = sessionOffset
    }
}

/// Transactionally appends one completed modern recording package to another project.
///
/// The source package is first copied into `target/takes/<uuid>`; only after its media is
/// in place are the target sidecars atomically replaced.  The source is removed last, so a
/// failed capture/import never damages the already editable target take.
public struct ProjectClipAppender {
    /// Computes the target `edit.json` that should be committed alongside an appended
    /// take.  The transform runs before the manifest commit point, so a thrown validation
    /// error leaves both packages untouched.  It receives the source-time offset where
    /// the take will be placed and its recorded duration.
    public typealias EditStateTransform = (EditState, Double, Double) throws -> EditState

    public init() {}

    @discardableResult
    public func append(sourceProjectURL: URL, to targetProjectURL: URL) async throws -> URL {
        try await appendDetails(sourceProjectURL: sourceProjectURL, to: targetProjectURL).projectURL
    }

    /// Same append transaction as `append(sourceProjectURL:to:)`, with the location and
    /// time offset of the copied take for optional post-commit work.  Callers must treat
    /// the returned result as valid only after this function succeeds.
    @discardableResult
    public func appendDetails(sourceProjectURL: URL, to targetProjectURL: URL) async throws -> AppendedProjectClip {
        try await appendDetails(sourceProjectURL: sourceProjectURL, to: targetProjectURL,
                                editStateTransform: Self.appendingEditState)
    }

    /// Appends media with a caller-supplied edit-state transform in the same filesystem
    /// transaction.  This is the primitive used by Replace Take: media remains append-only
    /// while the ordered edit segments choose where the newly appended take is played.
    @discardableResult
    public func appendDetails(sourceProjectURL: URL, to targetProjectURL: URL,
                              editStateTransform: @escaping EditStateTransform) async throws -> AppendedProjectClip {
        try Task.checkCancellation()
        guard sourceProjectURL.standardizedFileURL != targetProjectURL.standardizedFileURL else {
            throw ProjectClipAppendError.sameProject
        }

        let store = ProjectStore()
        let target = try store.loadManifest(from: targetProjectURL)
        let source = try store.loadManifest(from: sourceProjectURL)
        guard target.hasChunkTimeline(for: .screen) else {
            throw ProjectClipAppendError.targetNeedsChunkTimeline
        }
        guard source.hasChunkTimeline(for: .screen) else {
            throw ProjectClipAppendError.sourceNeedsChunkTimeline
        }
        guard target.width == source.width, target.height == source.height, target.fps == source.fps else {
            throw ProjectClipAppendError.incompatibleFormat
        }
        guard source.durationSeconds.isFinite, source.durationSeconds > 0 else {
            throw ProjectClipAppendError.invalidSourceDuration
        }

        let targetState = try store.loadEditState(from: targetProjectURL)
        let targetCursor = try cursorTimeline(in: targetProjectURL, manifest: target)
        let sourceCursor = try cursorTimeline(in: sourceProjectURL, manifest: source)
        try Task.checkCancellation()

        let id = UUID().uuidString.lowercased()
        let takesDirectory = targetProjectURL.appendingPathComponent("takes", isDirectory: true)
        let staging = takesDirectory.appendingPathComponent(".append-\(id)", isDirectory: true)
        let final = takesDirectory.appendingPathComponent(id, isDirectory: true)
        let relativeDirectory = "takes/\(id)"
        let fileManager = FileManager.default
        var manifestCommitted = false

        try fileManager.createDirectory(at: takesDirectory, withIntermediateDirectories: true)
        do {
            try fileManager.copyItem(at: sourceProjectURL, to: staging)
            try Task.checkCancellation()

            var merged = target
            merged.version = max(2, target.version)
            merged.durationSeconds += source.durationSeconds
            merged.mediaTracks = mergedTracks(target: target.mediaTracks ?? [], source: source.mediaTracks ?? [],
                                              offset: target.durationSeconds, directory: relativeDirectory)
            if target.cursorFile != nil || source.cursorFile != nil {
                merged.cursorFile = "cursor.json"
            }

            let edit = try editStateTransform(targetState, target.durationSeconds, source.durationSeconds)
            let cursor = CursorTimeline(events: (targetCursor.events + sourceCursor.events.map {
                CursorEvent(t: $0.t + target.durationSeconds, x: $0.x, y: $0.y, type: $0.type)
            }).sorted { $0.t < $1.t })

            // Make all paths referenced by the replacement manifest exist before replacing
            // any sidecar.  If a sidecar write fails, the source remains intact; the unused
            // copied directory is removed below and the old target JSON remains valid.
            try fileManager.moveItem(at: staging, to: final)
            try store.saveEditState(edit, to: targetProjectURL)
            if merged.cursorFile != nil { try store.saveCursorTimeline(cursor, to: targetProjectURL) }
            // The manifest is the commit point: until it is replaced, all current media
            // references still point at the old topology.  Do not observe cancellation
            // after this point — returning an error after a successful commit invites the
            // caller to append the same source twice.
            try store.saveManifest(merged, to: targetProjectURL)
            manifestCommitted = true
            // These files cover only the old microphone timeline and must never be shown
            // after the project duration changed. They are regenerated on editor open.
            try? fileManager.removeItem(at: targetProjectURL.appendingPathComponent("derived"))
            // Cleanup is deliberately best-effort.  A permission race can leave the source
            // as a harmless duplicate, but must not make a committed target look failed.
            try? fileManager.removeItem(at: sourceProjectURL)
            return AppendedProjectClip(projectURL: targetProjectURL, takeProjectURL: final,
                                       sessionOffset: target.durationSeconds)
        } catch {
            try? fileManager.removeItem(at: staging)
            if !manifestCommitted {
                // Restore sidecars if their pre-commit writes completed but the manifest
                // did not.  The old manifest remains the authority during this rollback.
                try? store.saveEditState(targetState, to: targetProjectURL)
                if target.cursorFile != nil {
                    try? store.saveCursorTimeline(targetCursor, to: targetProjectURL)
                } else {
                    try? fileManager.removeItem(at: targetProjectURL.appendingPathComponent("cursor.json"))
                }
                try? fileManager.removeItem(at: final)
            }
            throw error
        }
    }

    private static func appendingEditState(_ state: EditState, offset: Double,
                                           duration: Double) -> EditState {
        var next = state
        next.segments.append(EditSegment(id: "clip-\(UUID().uuidString.lowercased())", start: offset,
                                         end: offset + duration))
        next.updatedAt = ISO8601DateFormatter().string(from: Date())
        return next
    }

    private func cursorTimeline(in projectURL: URL, manifest: ProjectManifest) throws -> CursorTimeline {
        guard let file = manifest.cursorFile else { return CursorTimeline(events: []) }
        let url = projectURL.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { throw ProjectClipAppendError.missingCursor(url) }
        guard let timeline = try? JSONDecoder().decode(CursorTimeline.self, from: data) else {
            throw ProjectClipAppendError.corruptCursor(url)
        }
        return timeline
    }

    private func mergedTracks(target: [MediaTrackDescriptor], source: [MediaTrackDescriptor],
                              offset: Double, directory: String) -> [MediaTrackDescriptor] {
        MediaTrackRole.allCases.compactMap { role in
            let existing = target.first(where: { $0.role == role })?.chunks ?? []
            let nextSequence = (existing.map(\.sequence).max() ?? -1) + 1
            let incoming = source.first(where: { $0.role == role })?.chunks ?? []
            let appended = incoming.enumerated().map { index, chunk in
                MediaChunkDescriptor(relativePath: "\(directory)/\(chunk.relativePath)",
                                     sequence: nextSequence + index,
                                     sessionStart: chunk.sessionStart + offset,
                                     sessionEnd: chunk.sessionEnd + offset,
                                     mediaDuration: chunk.mediaDuration,
                                     state: chunk.state)
            }
            let chunks = existing + appended
            return chunks.isEmpty ? nil : MediaTrackDescriptor(role: role, chunks: chunks)
        }
    }
}
