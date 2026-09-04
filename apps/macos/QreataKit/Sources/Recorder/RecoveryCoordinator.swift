import Foundation
import EditModel

/// A non-fatal reason encountered while inspecting an interrupted take. Diagnostics are
/// deliberately value types so the launcher can surface them without depending on the
/// recorder's implementation details. One malformed package must never abort the scan of
/// the remaining recordings.
public enum RecoveryDiagnosticKind: String, Codable, Equatable, Sendable {
    case corruptJournal
    case noRecoverableChunks
    case invalidChunk
    case orphanMedia
    case writeFailed
}

public struct RecoveryDiagnostic: Equatable, Sendable {
    public let projectURL: URL
    public let kind: RecoveryDiagnosticKind
    public let detail: String

    public init(projectURL: URL, kind: RecoveryDiagnosticKind, detail: String) {
        self.projectURL = projectURL
        self.kind = kind
        self.detail = detail
    }
}

/// The result of one startup scan. `recovered` contains projects transitioned to the
/// normal editor/library format during this scan; diagnostics are best-effort and never
/// prevent other projects from being repaired.
public struct RecoveryScanResult: Equatable, Sendable {
    public let recovered: [URL]
    public let diagnostics: [RecoveryDiagnostic]

    public init(recovered: [URL] = [], diagnostics: [RecoveryDiagnostic] = []) {
        self.recovered = recovered
        self.diagnostics = diagnostics
    }
}

/// Repairs interrupted recordings from the durable journal and already sealed media.
///
/// This coordinator intentionally does not touch live recorder objects. It runs after a
/// relaunch (or while the library is loading), accepts only journal entries marked
/// `finalized`, and never deletes an asset. The currently open writer is ignored because
/// an unsealed MP4/M4A is not a durability guarantee after process termination.
public final class RecoveryCoordinator: @unchecked Sendable {
    public typealias DurationProbe = @Sendable (URL) async -> Double?
    public typealias Clock = @Sendable () -> String

    private let store: ProjectStore
    private let durationProbe: DurationProbe
    private let now: Clock

    public init(store: ProjectStore = ProjectStore(),
                durationProbe: @escaping DurationProbe = { url in
                    await MediaDurationProbe.duration(at: url)
                },
                now: @escaping Clock = {
                    ISO8601DateFormatter().string(from: Date())
                }) {
        self.store = store
        self.durationProbe = durationProbe
        self.now = now
    }

    /// Scans direct child `.qreataproj` packages. This is safe to call repeatedly: a
    /// project whose journal is already `.recovered` is left untouched, and all writes are
    /// deterministic atomic replacements. Corrupt journals are reported and skipped.
    public func scan(in directory: URL) async -> RecoveryScanResult {
        let projects: [URL]
        do {
            projects = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            .filter { $0.pathExtension == "qreataproj" }
            .sorted { $0.path < $1.path }
            // `contentsOfDirectory` resolves `/var` to `/private/var` and marks package
            // URLs as directories. Rebuild from the caller's directory so result URLs are
            // stable/equal to URLs the library and caller already hold.
            .map { item in
                URL(fileURLWithPath: directory.appendingPathComponent(item.lastPathComponent).path,
                    isDirectory: false)
            }
        } catch {
            return RecoveryScanResult(diagnostics: [RecoveryDiagnostic(
                projectURL: directory,
                kind: .writeFailed,
                detail: "Could not scan recordings directory: \(error)")])
        }

        var recovered: [URL] = []
        var diagnostics: [RecoveryDiagnostic] = []
        for projectURL in projects {
            guard FileManager.default.fileExists(atPath: projectURL.appendingPathComponent("recording.json").path)
            else { continue }

            let journal: RecordingJournal
            do {
                journal = try store.loadRecordingJournal(from: projectURL)
            } catch {
                let diagnostic = RecoveryDiagnostic(projectURL: projectURL, kind: .corruptJournal,
                                                    detail: String(describing: error))
                diagnostics.append(diagnostic)
                FileLog.log("RecoveryCoordinator: corrupt journal at \(projectURL.path): \(error)")
                continue
            }

            // A completed/repaired project is already safe. Keeping `.recovered` in the
            // journal lets the library show the provenance badge without another rewrite.
            guard journal.lifecycle != .finalized, journal.lifecycle != .recovered else { continue }
            let outcome = await recover(projectURL: projectURL, journal: journal)
            recovered.append(contentsOf: outcome.recovered)
            diagnostics.append(contentsOf: outcome.diagnostics)
        }
        return RecoveryScanResult(recovered: recovered, diagnostics: diagnostics)
    }

    /// Compatibility spelling for callers that describe this operation as recovery rather
    /// than a startup scan.
    public func recover(in directory: URL) async -> RecoveryScanResult {
        await scan(in: directory)
    }

    private struct ProjectRecoveryOutcome {
        var recovered: [URL] = []
        var diagnostics: [RecoveryDiagnostic] = []
    }

    private func recover(projectURL: URL, journal: RecordingJournal) async -> ProjectRecoveryOutcome {
        var outcome = ProjectRecoveryOutcome()
        let sealed = journal.chunks.filter { $0.lifecycle == .finalized }
        guard !sealed.isEmpty else {
            let diagnostic = RecoveryDiagnostic(projectURL: projectURL, kind: .noRecoverableChunks,
                                                detail: "No sealed chunks were found; the open current writer was left untouched.")
            outcome.diagnostics.append(diagnostic)
            FileLog.log("RecoveryCoordinator: no sealed chunks at \(projectURL.path)")
            return outcome
        }

        var descriptors: [MediaTrackRole: [MediaChunkDescriptor]] = [:]
        let referencedFiles = Set(journal.chunks.map(\.file))
        let orphanFiles = mediaFiles(in: projectURL).filter { !referencedFiles.contains($0) }
        if !orphanFiles.isEmpty {
            let diagnostic = RecoveryDiagnostic(
                projectURL: projectURL, kind: .orphanMedia,
                detail: "Unreferenced media was left untouched: \(orphanFiles.joined(separator: ", "))")
            outcome.diagnostics.append(diagnostic)
            FileLog.log("RecoveryCoordinator: orphan media at \(projectURL.path): \(orphanFiles.joined(separator: ", "))")
        }
        for chunk in sealed {
            guard let role = MediaTrackRole(rawValue: chunk.track.rawValue),
                  let start = chunk.sessionStartSeconds,
                  let declaredEnd = chunk.sessionEndSeconds,
                  start.isFinite, declaredEnd.isFinite,
                  declaredEnd > start,
                  let mediaURL = safeMediaURL(projectURL: projectURL, relativePath: chunk.file)
            else {
                outcome.diagnostics.append(RecoveryDiagnostic(
                    projectURL: projectURL, kind: .invalidChunk,
                    detail: "Invalid sealed chunk metadata: \(chunk.file)"))
                continue
            }

            guard let probedDuration = await durationProbe(mediaURL),
                  probedDuration.isFinite, probedDuration > 0
            else {
                outcome.diagnostics.append(RecoveryDiagnostic(
                    projectURL: projectURL, kind: .invalidChunk,
                    detail: "Sealed chunk is missing or not playable: \(chunk.file)"))
                continue
            }

            // A partially-written tail can have a shorter playable duration than the
            // journal boundary. Preserve the actual playable prefix and expose the rest as
            // a gap through TrackTimeResolver rather than shifting later media earlier.
            let end = min(declaredEnd, start + probedDuration)
            guard end > start else { continue }
            let mappedTimes = TrackSessionTimeMapper.sessionTimes(
                localStart: start,
                localEnd: end,
                trackStartHostTime: trackStartHostTime(for: chunk.track, journal: journal),
                sessionStartHostTime: journal.sessionStartHostTime)
            descriptors[role, default: []].append(MediaChunkDescriptor(
                relativePath: chunk.file, sequence: chunk.sequence,
                // Writers checkpoint boundaries in their own local zero. Translate them
                // with the same host-time anchor mapping used by RecordingSession's clean
                // stop path; a camera/screen can legitimately start before or after the
                // common session epoch.
                sessionStart: mappedTimes.start, sessionEnd: mappedTimes.end,
                mediaDuration: min(probedDuration, end - start), state: .sealed))
        }

        let screenChunks = (descriptors[.screen] ?? []).sorted(by: chunkOrder)
        let contiguousScreen = contiguousPrefix(screenChunks)
        guard let lastScreenEnd = contiguousScreen.last?.sessionEnd, lastScreenEnd > 0 else {
            if hasLikelyOrphanMedia(in: projectURL) {
                outcome.diagnostics.append(RecoveryDiagnostic(
                    projectURL: projectURL, kind: .orphanMedia,
                    detail: "Media files exist but are not referenced by a recoverable sealed chunk."))
            }
            outcome.diagnostics.append(RecoveryDiagnostic(
                projectURL: projectURL, kind: .noRecoverableChunks,
                detail: "No contiguous screen timeline could be recovered."))
            FileLog.log("RecoveryCoordinator: no contiguous screen timeline at \(projectURL.path)")
            return outcome
        }
        let screenEnd = lastScreenEnd

        // Never advertise media beyond the screen timeline. Other sources can start late
        // or end early; TrackTimeResolver represents those intervals as explicit gaps.
        descriptors[.screen] = contiguousScreen
        for role in MediaTrackRole.allCases where role != .screen {
            descriptors[role] = (descriptors[role] ?? [])
                .filter { $0.sessionStart < screenEnd }
                .map { descriptor in
                    var trimmed = descriptor
                    trimmed.sessionEnd = min(trimmed.sessionEnd, screenEnd)
                    trimmed.mediaDuration = min(trimmed.mediaDuration, trimmed.sessionEnd - trimmed.sessionStart)
                    return trimmed
                }
                .filter { $0.sessionEnd > $0.sessionStart }
                .sorted(by: chunkOrder)
        }

        // A journal can contain an enabled track whose writer never produced a playable
        // chunk (or whose only chunk is corrupt). Do not advertise that missing source in
        // the repaired manifest; the editor must not chase a phantom camera.mp4/mic.m4a.
        let hasCamera = !(descriptors[.camera] ?? []).isEmpty
        let hasMic = !(descriptors[.microphone] ?? []).isEmpty
        let hasCursor = FileManager.default.fileExists(atPath: projectURL.appendingPathComponent("cursor.json").path)
        var manifest = ProjectManifest.standard(
            duration: screenEnd,
            width: journal.width,
            height: journal.height,
            fps: journal.fps,
            hasCamera: hasCamera,
            hasMic: hasMic,
            hasCursor: hasCursor,
            now: journal.createdAt,
            recordingMode: journal.recordingMode ?? .screen,
            cameraCanvasFormat: journal.cameraCanvasFormat)
        manifest.screenFile = contiguousScreen.first?.relativePath ?? manifest.screenFile
        if hasCamera { manifest.cameraFile = descriptors[.camera]?.first?.relativePath ?? "camera.mp4" }
        if hasMic { manifest.micFile = descriptors[.microphone]?.first?.relativePath ?? "mic.m4a" }
        manifest.mediaTracks = MediaTrackRole.allCases.compactMap { role in
            guard let chunks = descriptors[role], !chunks.isEmpty else { return nil }
            return MediaTrackDescriptor(role: role, chunks: chunks)
        }

        do {
            try store.saveManifest(manifest, to: projectURL)
            try saveRecoveredEditState(at: projectURL, duration: screenEnd, now: journal.createdAt)
            try saveRecoveredCursor(at: projectURL)

            var repairedJournal = journal
            repairedJournal.lifecycle = .recovered
            repairedJournal.durationSeconds = screenEnd
            repairedJournal.updatedAt = now()
            try store.updateRecordingJournal(repairedJournal, at: projectURL)
            outcome.recovered = [projectURL]
            FileLog.log("RecoveryCoordinator: recovered \(projectURL.path) through \(screenEnd)s")
        } catch {
            let diagnostic = RecoveryDiagnostic(projectURL: projectURL, kind: .writeFailed,
                                                detail: String(describing: error))
            outcome.diagnostics.append(diagnostic)
            FileLog.log("RecoveryCoordinator: write failed at \(projectURL.path): \(error)")
        }
        return outcome
    }

    private func saveRecoveredEditState(at projectURL: URL, duration: Double, now: String) throws {
        var state = (try? store.loadEditState(from: projectURL))
            ?? EditState.initial(duration: duration, now: now)
        if state.segments.isEmpty {
            state.segments = [EditSegment(id: "s1", start: 0, end: duration)]
        } else {
            // The skeleton has one segment. Preserve any user-side style/effect edits from
            // a previous attempt while ensuring the recoverable timeline is not longer than
            // its media.
            state.segments = state.segments.compactMap { segment in
                let start = max(0, min(duration, segment.start))
                let end = max(start, min(duration, segment.end))
                guard end > start else { return nil }
                return EditSegment(id: segment.id, start: start, end: end)
            }
            if state.segments.isEmpty {
                state.segments = [EditSegment(id: "s1", start: 0, end: duration)]
            }
        }
        state.updatedAt = now
        try store.saveEditState(state, to: projectURL)
    }

    private func saveRecoveredCursor(at projectURL: URL) throws {
        // A cursor sidecar may be absent if the process died before polling initialized. In
        // that case writing an empty timeline keeps the recovered project self-contained.
        let timeline = (try? store.loadCursorTimeline(from: projectURL))
            ?? CursorTimeline(events: [])
        try store.saveCursorTimeline(timeline, to: projectURL)
    }

    private func safeMediaURL(projectURL: URL, relativePath: String) -> URL? {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else { return nil }
        let root = projectURL.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = projectURL.appendingPathComponent(relativePath).standardizedFileURL
            .resolvingSymlinksInPath()
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard candidate.path.hasPrefix(rootPath) else { return nil }
        return candidate
    }

    private func contiguousPrefix(_ chunks: [MediaChunkDescriptor]) -> [MediaChunkDescriptor] {
        var result: [MediaChunkDescriptor] = []
        // The first screen chunk can be early/late relative to session t=0. Start at its
        // translated session boundary rather than assuming every writer's local zero is
        // already the common session epoch.
        guard let first = chunks.first else { return [] }
        var cursor = first.sessionStart
        for chunk in chunks {
            let epsilon = 0.05
            guard chunk.sessionStart <= cursor + epsilon else { break }
            guard chunk.sessionEnd > cursor else { continue }
            var clipped = chunk
            if clipped.sessionStart < cursor {
                let trim = cursor - clipped.sessionStart
                clipped.sessionStart = cursor
                clipped.mediaDuration = max(0, clipped.mediaDuration - trim)
            }
            clipped.sessionEnd = min(clipped.sessionEnd, clipped.sessionStart + clipped.mediaDuration)
            guard clipped.sessionEnd > clipped.sessionStart else { continue }
            result.append(clipped)
            cursor = clipped.sessionEnd
        }
        return result
    }

    private func trackStartHostTime(for track: RecordingTrack, journal: RecordingJournal) -> Double? {
        switch track {
        case .screen: return journal.screenStartHostTime
        case .camera: return journal.cameraStartHostTime
        case .microphone: return journal.micStartHostTime
        // Audio and screen chunks come from one ScreenCaptureKit stream and encode their
        // journal boundaries against the same PTS origin.  Apply the screen anchor again
        // during recovery so a nonzero session offset cannot split audio from video.
        case .systemAudio: return journal.screenStartHostTime
        }
    }

    private func hasLikelyOrphanMedia(in projectURL: URL) -> Bool {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: projectURL.path) else { return false }
        return files.contains { name in
            (name.hasPrefix("screen") || name.hasPrefix("system-audio") || name.hasPrefix("camera") || name.hasPrefix("mic")) &&
                (name.hasSuffix(".mp4") || name.hasSuffix(".m4a"))
        }
    }

    private func mediaFiles(in projectURL: URL) -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: projectURL.path) else { return [] }
        return files.filter { name in
            (name.hasPrefix("screen") || name.hasPrefix("camera") || name.hasPrefix("mic") || name.hasPrefix("system")) &&
                (name.hasSuffix(".mp4") || name.hasSuffix(".m4a"))
        }.sorted()
    }

    private func chunkOrder(_ lhs: MediaChunkDescriptor, _ rhs: MediaChunkDescriptor) -> Bool {
        if lhs.sessionStart != rhs.sessionStart { return lhs.sessionStart < rhs.sessionStart }
        return lhs.sequence < rhs.sequence
    }
}
