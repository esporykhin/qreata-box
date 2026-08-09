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

    /// Host-clock timestamps (same clock, seconds) at which each track actually began
    /// capturing media, and at which the session itself started. Optional and additive so
    /// older manifests without them still decode; lets the future `RenderEngine` align
    /// tracks whose t=0 landed at different real moments.
    public var screenStartHostTime: Double?
    public var cameraStartHostTime: Double?
    public var micStartHostTime: Double?
    public var sessionStartHostTime: Double?

    public init(version: Int, createdAt: String, screenFile: String, cameraFile: String?,
                micFile: String?, cursorFile: String?, durationSeconds: Double,
                width: Int, height: Int, fps: Int,
                screenStartHostTime: Double? = nil, cameraStartHostTime: Double? = nil,
                micStartHostTime: Double? = nil, sessionStartHostTime: Double? = nil) {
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
        self.screenStartHostTime = screenStartHostTime
        self.cameraStartHostTime = cameraStartHostTime
        self.micStartHostTime = micStartHostTime
        self.sessionStartHostTime = sessionStartHostTime
    }

    /// Builds a manifest with the canonical asset filenames, using `nil` for disabled tracks.
    public static func standard(duration: Double, width: Int, height: Int, fps: Int,
                                hasCamera: Bool, hasMic: Bool, hasCursor: Bool,
                                now: String,
                                screenStartHostTime: Double? = nil,
                                cameraStartHostTime: Double? = nil,
                                micStartHostTime: Double? = nil,
                                sessionStartHostTime: Double? = nil) -> ProjectManifest {
        ProjectManifest(version: 1, createdAt: now,
                        screenFile: "screen.mp4",
                        cameraFile: hasCamera ? "camera.mp4" : nil,
                        micFile: hasMic ? "mic.m4a" : nil,
                        cursorFile: hasCursor ? "cursor.json" : nil,
                        durationSeconds: duration, width: width, height: height, fps: fps,
                        screenStartHostTime: screenStartHostTime,
                        cameraStartHostTime: cameraStartHostTime,
                        micStartHostTime: micStartHostTime,
                        sessionStartHostTime: sessionStartHostTime)
    }
}
