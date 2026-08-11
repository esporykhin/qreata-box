import Foundation
import EditModel

/// Errors thrown while reading a `.qreataproj` bundle.
public enum ProjectStoreError: Error, Equatable {
    case notAProject(URL)
    case corruptManifest(URL)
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

    /// Creates the project directory and writes `project.json` (the manifest) and
    /// `edit.json` (the initial edit state derived from the manifest's duration/createdAt).
    /// `initialCameraLayer`, when non-nil (a camera virtual-background effect was chosen
    /// before recording — see `RecorderViewModel.cameraBackground`), seeds `edit.json`'s
    /// `cameraLayer` directly instead of leaving it `nil` until the user first opens the
    /// editor's "Камера" section.
    public func create(at url: URL, manifest: ProjectManifest, initialCameraLayer: CameraLayer? = nil) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try encoder.encode(manifest).write(to: url.appendingPathComponent("project.json"))
        let state = EditState.initial(duration: manifest.durationSeconds,
                                      now: manifest.createdAt,
                                      cameraLayer: initialCameraLayer)
        try saveEditState(state, to: url)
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
        try encoder.encode(state).write(to: url.appendingPathComponent("edit.json"))
    }

    /// Writes `cursor.json`.
    public func saveCursorTimeline(_ timeline: CursorTimeline, to url: URL) throws {
        try encoder.encode(timeline).write(to: url.appendingPathComponent("cursor.json"))
    }

    /// Resolves a media file's URL inside the project directory.
    public func mediaURL(in url: URL, file: String) -> URL {
        url.appendingPathComponent(file)
    }
}
