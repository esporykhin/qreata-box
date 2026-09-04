import Foundation
import EditModel
import Transcription

/// Errors thrown while reading a `.qreataproj` bundle.
public enum ProjectStoreError: Error, Equatable {
    case notAProject(URL)
    case corruptManifest(URL)
    case noRecordingJournal(URL)
    case corruptRecordingJournal(URL)
}

/// File IO for the `.qreataproj` bundle: a directory containing `project.json`,
/// `edit.json`, `cursor.json`, and media files. The `.qreataproj` extension itself
/// is added by the caller — this type just operates on the directory URL it is given.
public struct ProjectStore {
    public init() {}

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private func writeAtomically(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    private func writeAtomically<T: Encodable>(_ value: T, to url: URL) throws {
        try writeAtomically(encoder.encode(value), to: url)
    }

    /// Creates the project directory and writes `project.json` (the manifest) and
    /// `edit.json` (the initial edit state derived from the manifest's duration/createdAt).
    /// `initialCameraLayer`, when non-nil (a camera virtual-background effect was chosen
    /// before recording — see `RecorderViewModel.cameraBackground`), seeds `edit.json`'s
    /// `cameraLayer` directly instead of leaving it `nil` until the user first opens the
    /// editor's "Камера" section. `initialCursorLayer` does the same for `cursorLayer`
    /// (see `RecorderViewModel.cursorEnabled`).
    public func create(at url: URL, manifest: ProjectManifest, initialCameraLayer: CameraLayer? = nil,
                       initialCursorLayer: CursorLayer? = nil,
                       captionsEnabled: Bool? = nil) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try saveManifest(manifest, to: url)
        let state = EditState.initial(duration: manifest.durationSeconds,
                                      now: manifest.createdAt,
                                      cameraLayer: initialCameraLayer,
                                      cursorLayer: initialCursorLayer,
                                      captionsEnabled: captionsEnabled)
        try saveEditState(state, to: url)
    }

    /// Writes a completed-project manifest without touching `edit.json`.
    ///
    /// Recovery uses this instead of `create(at:manifest:)`: an interrupted project already
    /// has an edit sidecar (and possibly user edits from a previous repair attempt), so
    /// resetting it while rebuilding `project.json` would lose state. Keeping this small
    /// primitive on the store also makes the manifest write participate in the same atomic
    /// replacement/flush contract as every other project sidecar.
    public func saveManifest(_ manifest: ProjectManifest, to url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try writeAtomically(manifest, to: url.appendingPathComponent("project.json"))
    }

    /// Creates the crash-recovery skeleton before any writer starts.  It intentionally
    /// contains no `project.json`: that file means a completed, editor-ready project.
    /// `recording.json`, `edit.json`, and an empty `cursor.json` are individually written
    /// atomically and flushed before this method returns.
    public func beginRecording(at url: URL,
                               journal: RecordingJournal,
                               initialCameraLayer: CameraLayer? = nil,
                               initialCursorLayer: CursorLayer? = nil,
                               captionsEnabled: Bool? = nil) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try writeAtomically(journal, to: url.appendingPathComponent("recording.json"))
        let state = EditState.initial(duration: journal.durationSeconds ?? 0,
                                      now: journal.createdAt,
                                      cameraLayer: initialCameraLayer,
                                      cursorLayer: initialCursorLayer,
                                      captionsEnabled: captionsEnabled)
        try saveEditState(state, to: url)
        try saveCursorTimeline(CursorTimeline(events: []), to: url)
    }

    /// Loads the journal for an in-progress or recently finalized recording.
    public func loadRecordingJournal(from url: URL) throws -> RecordingJournal {
        let file = url.appendingPathComponent("recording.json")
        guard let data = try? Data(contentsOf: file) else { throw ProjectStoreError.noRecordingJournal(url) }
        guard let journal = try? JSONDecoder().decode(RecordingJournal.self, from: data)
        else { throw ProjectStoreError.corruptRecordingJournal(url) }
        return journal
    }

    /// Replaces the journal atomically.  Callers own lifecycle validation because recovery
    /// tools may need to annotate an interrupted recording without pretending it completed.
    public func updateRecordingJournal(_ journal: RecordingJournal, at url: URL) throws {
        try writeAtomically(journal, to: url.appendingPathComponent("recording.json"))
    }

    /// Finds every non-finalized project directly inside `directory`, including failed and
    /// future recovered takes.  A malformed journal is isolated to its own project and
    /// skipped, so one damaged folder cannot hide the rest.
    public func discoverRecoverableRecordings(in directory: URL) -> [RecoverableRecording] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else { return [] }

        return children
            .filter { $0.pathExtension == "qreataproj" }
            .sorted { $0.path < $1.path }
            .compactMap { projectURL in
                guard let journal = try? loadRecordingJournal(from: projectURL),
                      journal.lifecycle != .finalized else { return nil }
                return RecoverableRecording(projectURL: projectURL, journal: journal)
            }
    }

    /// Reads `project.json`. Throws `.notAProject` if the file is missing,
    /// `.corruptManifest` if it exists but fails to decode.
    public func loadManifest(from url: URL) throws -> ProjectManifest {
        let file = url.appendingPathComponent("project.json")
        guard let data = try? Data(contentsOf: file) else { throw ProjectStoreError.notAProject(url) }
        guard let manifest = try? JSONDecoder().decode(ProjectManifest.self, from: data)
        else { throw ProjectStoreError.corruptManifest(url) }
        return manifest
    }

    public func loadEditState(from url: URL) throws -> EditState {
        let data = try Data(contentsOf: url.appendingPathComponent("edit.json"))
        return try JSONDecoder().decode(EditState.self, from: data)
    }

    public func saveEditState(_ state: EditState, to url: URL) throws {
        try writeAtomically(state, to: url.appendingPathComponent("edit.json"))
    }

    /// Writes `cursor.json`.
    public func saveCursorTimeline(_ timeline: CursorTimeline, to url: URL) throws {
        try writeAtomically(timeline, to: url.appendingPathComponent("cursor.json"))
    }

    /// Reads `cursor.json` — the counterpart `saveCursorTimeline` has lacked until now
    /// (cursor events have always been recorded, but nothing read them back for drawing).
    /// Throws (rather than defaulting to an empty timeline) on a missing/corrupt file so
    /// callers that care about the distinction can react to it; callers that just want
    /// "cursor overlay, if any" (`EditorViewModel`) fall back to an empty timeline
    /// themselves via `try?`.
    public func loadCursorTimeline(from url: URL) throws -> CursorTimeline {
        let data = try Data(contentsOf: url.appendingPathComponent("cursor.json"))
        return try JSONDecoder().decode(CursorTimeline.self, from: data)
    }

    /// Resolves a media file's URL inside the project directory.
    public func mediaURL(in url: URL, file: String) -> URL {
        url.appendingPathComponent(file)
    }

    /// Writes `transcript.json` — the on-device speech-to-text result for the project's
    /// mic track (see the `Transcription` module).
    public func saveTranscript(_ transcript: Transcript, to url: URL) throws {
        try writeAtomically(transcript, to: url.appendingPathComponent("transcript.json"))
    }

    /// Reads `transcript.json`. Throws if the file is missing/corrupt — callers that
    /// treat "no transcript yet" as a normal state (`TranscriptionViewModel`) use `try?`
    /// rather than a default value, mirroring `loadCursorTimeline`.
    public func loadTranscript(from url: URL) throws -> Transcript {
        let data = try Data(contentsOf: url.appendingPathComponent("transcript.json"))
        return try JSONDecoder().decode(Transcript.self, from: data)
    }

    /// Whether `transcript.json` exists in the project directory — lets callers decide
    /// "load" vs. "start transcribing" without needing to catch a throw.
    public func hasTranscript(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("transcript.json").path)
    }

    /// Removes `transcript.json` so a fresh engine run can replace it — used by the
    /// Script panel's «Обновить транскрипт» action for projects transcribed before
    /// word-level timing shipped. A no-op (not an error) when the file doesn't exist.
    public func deleteTranscript(at url: URL) throws {
        let fileURL = url.appendingPathComponent("transcript.json")
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}
