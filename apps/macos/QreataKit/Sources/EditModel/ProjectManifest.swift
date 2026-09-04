import Foundation

/// One restart the screen track made into a fresh file after ScreenCaptureKit's stream died
/// mid-recording (see `ScreenTrackRecorderLive`'s `didStopWithError` handling) — `file` is
/// the continuation's filename (sibling of `screenFile`), `startHostTime` the same host
/// clock `ProjectManifest.screenStartHostTime` uses, stamped when the restarted stream's
/// writer session actually began. Consumers that don't know this type (older manifests, or
/// code that hasn't been taught to stitch continuations together yet) can ignore it — it's
/// purely additive.
public struct ScreenContinuation: Codable, Equatable {
    public var file: String
    public var startHostTime: Double

    public init(file: String, startHostTime: Double) {
        self.file = file
        self.startHostTime = startHostTime
    }
}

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

    /// Additional screen segments recorded after the stream died and was automatically
    /// restarted mid-recording (see `ScreenContinuation`'s doc comment) — `nil`/empty for
    /// the overwhelming common case (no restart needed) and for every manifest written
    /// before this field existed, both of which decode the same way.
    public var screenContinuations: [ScreenContinuation]?

    /// Crash-safe media chunks keyed by source role.  This is additive to the original
    /// single-file fields above: an absent key retains the v1 package contract exactly,
    /// while a present role opts that track into the session-time chunk resolver.
    public var mediaTracks: [MediaTrackDescriptor]?

    /// User-chosen recording name shown in the library; additive-optional — `nil` for
    /// every manifest written before renaming existed, and for any recording the user
    /// hasn't renamed yet, in which case the library falls back to a date-derived title.
    public var displayName: String?
    /// Additive recording intent. Missing means a legacy screen recording.
    public var recordingMode: RecordingMode?
    /// Chosen output frame for a camera-only recording.
    public var cameraCanvasFormat: CameraCanvasFormat?

    public init(version: Int, createdAt: String, screenFile: String, cameraFile: String?,
                micFile: String?, cursorFile: String?, durationSeconds: Double,
                width: Int, height: Int, fps: Int,
                screenStartHostTime: Double? = nil, cameraStartHostTime: Double? = nil,
                micStartHostTime: Double? = nil, sessionStartHostTime: Double? = nil,
                screenContinuations: [ScreenContinuation]? = nil,
                mediaTracks: [MediaTrackDescriptor]? = nil,
                displayName: String? = nil,
                recordingMode: RecordingMode? = nil,
                cameraCanvasFormat: CameraCanvasFormat? = nil) {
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
        self.screenContinuations = screenContinuations
        self.mediaTracks = mediaTracks
        self.displayName = displayName
        self.recordingMode = recordingMode
        self.cameraCanvasFormat = cameraCanvasFormat
    }

    /// Builds a manifest with the canonical asset filenames, using `nil` for disabled tracks.
    public static func standard(duration: Double, width: Int, height: Int, fps: Int,
                                hasCamera: Bool, hasMic: Bool, hasCursor: Bool,
                                now: String,
                                screenStartHostTime: Double? = nil,
                                cameraStartHostTime: Double? = nil,
                                micStartHostTime: Double? = nil,
                                sessionStartHostTime: Double? = nil,
                                screenContinuations: [ScreenContinuation] = [],
                                recordingMode: RecordingMode = .screen,
                                cameraCanvasFormat: CameraCanvasFormat? = nil) -> ProjectManifest {
        ProjectManifest(version: 1, createdAt: now,
                        screenFile: "screen.mp4",
                        cameraFile: hasCamera ? "camera.mp4" : nil,
                        micFile: hasMic ? "mic.m4a" : nil,
                        cursorFile: hasCursor ? "cursor.json" : nil,
                        durationSeconds: duration, width: width, height: height, fps: fps,
                        screenStartHostTime: screenStartHostTime,
                        cameraStartHostTime: cameraStartHostTime,
                        micStartHostTime: micStartHostTime,
                        sessionStartHostTime: sessionStartHostTime,
                        screenContinuations: screenContinuations.isEmpty ? nil : screenContinuations,
                        recordingMode: recordingMode,
                        cameraCanvasFormat: cameraCanvasFormat)
    }

    /// The raw descriptors for a role.  Callers that need only usable media should use
    /// `TrackTimeResolver`, which filters unsealed/malformed chunks and preserves gaps.
    public func mediaChunks(for role: MediaTrackRole) -> [MediaChunkDescriptor] {
        mediaTracks?.first(where: { $0.role == role })?.chunks ?? []
    }

    public func hasChunkTimeline(for role: MediaTrackRole) -> Bool {
        !mediaChunks(for: role).isEmpty
    }

    public var isCameraOnly: Bool { recordingMode == .cameraOnly }
}
