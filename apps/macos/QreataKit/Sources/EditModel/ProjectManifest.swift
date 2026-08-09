import Foundation

/// Schema for the `project.json` manifest inside a `.qreataproj` package.
/// Model only — reading/writing the package on disk happens in the Recorder module (Plan 2).
public struct ProjectManifest: Codable, Equatable {
    public var version: Int
    public var createdAt: String
    public var screenFile: String
    public var cameraFile: String?
    public var micFile: String?
    public var cursorFile: String?
    public var durationSeconds: Double
    public var width: Int
    public var height: Int
    public var fps: Int

    public init(version: Int, createdAt: String, screenFile: String, cameraFile: String?,
                micFile: String?, cursorFile: String?, durationSeconds: Double,
                width: Int, height: Int, fps: Int) {
        self.version = version
        self.createdAt = createdAt
        self.screenFile = screenFile
        self.cameraFile = cameraFile
        self.micFile = micFile
        self.cursorFile = cursorFile
        self.durationSeconds = durationSeconds
        self.width = width
        self.height = height
        self.fps = fps
    }

    /// Builds a manifest with the canonical asset filenames, using `nil` for disabled tracks.
    public static func standard(duration: Double, width: Int, height: Int, fps: Int,
                                hasCamera: Bool, hasMic: Bool, hasCursor: Bool,
                                now: String) -> ProjectManifest {
        ProjectManifest(version: 1, createdAt: now,
                        screenFile: "screen.mp4",
                        cameraFile: hasCamera ? "camera.mp4" : nil,
                        micFile: hasMic ? "mic.m4a" : nil,
                        cursorFile: hasCursor ? "cursor.json" : nil,
                        durationSeconds: duration, width: width, height: height, fps: fps)
    }
}
