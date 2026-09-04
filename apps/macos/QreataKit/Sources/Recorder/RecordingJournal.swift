import Foundation
import EditModel

/// Durable state of a recording project while its media writers are still active.
///
/// `project.json` remains the completed-project format and is deliberately not written
/// until the normal stop path has produced a usable manifest.  The journal is a separate,
/// additive file (`recording.json`) so an abrupt process termination never makes a partial
/// take look like a completed project.  Version 1 describes the current, monolithic writer
/// layout truthfully: each enabled track has one open asset, not a recoverable rolling
/// media segment.  Future rolling recording can add multiple chunks without changing the
/// recovery discovery contract.
public struct RecordingJournal: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    /// Stable identity assigned before writers start.  It survives every journal rewrite
    /// and is intentionally independent of the project folder name, which users may rename.
    public var sessionID: String
    public var lifecycle: ProjectLifecycle
    public var createdAt: String
    public var updatedAt: String
    public var durationSeconds: Double?
    public var width: Int
    public var height: Int
    public var fps: Int
    /// Host-clock anchors are persisted before normal project finalization, so a recovered
    /// chunk topology retains the same track-to-session alignment as a clean manifest.
    /// Optional/additive: interrupted projects written before rolling tracks decode intact.
    public var sessionStartHostTime: Double?
    public var screenStartHostTime: Double?
    public var cameraStartHostTime: Double?
    public var micStartHostTime: Double?
    public var recordingMode: RecordingMode?
    public var cameraCanvasFormat: CameraCanvasFormat?
    public var chunks: [TrackChunk]

    public init(version: Int = RecordingJournal.currentVersion,
                sessionID: String = UUID().uuidString,
                lifecycle: ProjectLifecycle,
                createdAt: String,
                updatedAt: String,
                durationSeconds: Double? = nil,
                width: Int,
                height: Int,
                fps: Int,
                sessionStartHostTime: Double? = nil,
                screenStartHostTime: Double? = nil,
                cameraStartHostTime: Double? = nil,
                micStartHostTime: Double? = nil,
                recordingMode: RecordingMode? = nil,
                cameraCanvasFormat: CameraCanvasFormat? = nil,
                chunks: [TrackChunk]) {
        self.version = version
        self.sessionID = sessionID
        self.lifecycle = lifecycle
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.durationSeconds = durationSeconds
        self.width = width
        self.height = height
        self.fps = fps
        self.sessionStartHostTime = sessionStartHostTime
        self.screenStartHostTime = screenStartHostTime
        self.cameraStartHostTime = cameraStartHostTime
        self.micStartHostTime = micStartHostTime
        self.recordingMode = recordingMode
        self.cameraCanvasFormat = cameraCanvasFormat
        self.chunks = chunks
    }

    private enum CodingKeys: String, CodingKey {
        case version, sessionID, lifecycle, createdAt, updatedAt, durationSeconds
        case width, height, fps, sessionStartHostTime, screenStartHostTime
        case cameraStartHostTime, micStartHostTime, recordingMode, cameraCanvasFormat, chunks
    }

    /// The first shipped journal format briefly lacked `sessionID`.  Decode it into a
    /// deterministic legacy identity so reading old interrupted takes remains possible;
    /// the next atomic journal update persists that identity alongside the other fields.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        lifecycle = try container.decode(ProjectLifecycle.self, forKey: .lifecycle)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        sessionID = try container.decodeIfPresent(String.self, forKey: .sessionID)
            ?? "legacy-\(createdAt)"
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
        fps = try container.decode(Int.self, forKey: .fps)
        sessionStartHostTime = try container.decodeIfPresent(Double.self, forKey: .sessionStartHostTime)
        screenStartHostTime = try container.decodeIfPresent(Double.self, forKey: .screenStartHostTime)
        cameraStartHostTime = try container.decodeIfPresent(Double.self, forKey: .cameraStartHostTime)
        micStartHostTime = try container.decodeIfPresent(Double.self, forKey: .micStartHostTime)
        recordingMode = try container.decodeIfPresent(RecordingMode.self, forKey: .recordingMode)
        cameraCanvasFormat = try container.decodeIfPresent(CameraCanvasFormat.self, forKey: .cameraCanvasFormat)
        chunks = try container.decode([TrackChunk].self, forKey: .chunks)
    }

    /// The exact track assets the current recorder opens at the start of a take.  These
    /// entries are intentionally marked `.open` until each writer has completed; an open
    /// MP4/M4A may not be playable after force termination, so callers must not advertise
    /// an unrecoverable monolithic asset as a guaranteed saved chunk.
    public static func initial(dimensions: Dimensions,
                               fps: Int,
                               hasCamera: Bool,
                               hasMic: Bool,
                               hasSystemAudio: Bool = true,
                               recordingMode: RecordingMode = .screen,
                               cameraCanvasFormat: CameraCanvasFormat? = nil,
                               sessionID: String = UUID().uuidString,
                               now: String) -> RecordingJournal {
        // ScreenCaptureKit audio is always requested alongside screen capture, but it is
        // persisted separately.  An empty/open entry is intentionally not recoverable;
        // only a sealed `.m4a` is advertised after a crash.
        var chunks = [TrackChunk(track: .screen, file: "screen.mp4")]
        if hasSystemAudio { chunks.append(TrackChunk(track: .systemAudio, file: "system-audio.m4a")) }
        if hasCamera { chunks.append(TrackChunk(track: .camera, file: "camera.mp4")) }
        if hasMic { chunks.append(TrackChunk(track: .microphone, file: "mic.m4a")) }
        return RecordingJournal(sessionID: sessionID, lifecycle: .recording, createdAt: now, updatedAt: now,
                                width: dimensions.width, height: dimensions.height,
                                fps: fps, recordingMode: recordingMode,
                                cameraCanvasFormat: cameraCanvasFormat, chunks: chunks)
    }
}

/// Lifecycle for the crash-recovery journal.  Only `.finalized` is a completed take; the
/// other two states are deliberately surfaced by recovery discovery after a relaunch.
public enum ProjectLifecycle: String, Codable, Equatable, Sendable {
    case recording
    case paused
    case finalizing
    case finalized
    /// Writers never reached a healthy running state, or a startup failure left assets that
    /// need inspection.  This is intentionally discoverable rather than silently discarded.
    case failed
    /// Reserved for a future repair/import pass that has reconstructed an interrupted take
    /// but has not yet produced a normal finalized manifest.
    case recovered
}

/// Logical source of a media asset in a recording project.
public enum RecordingTrack: String, Codable, Equatable, Sendable {
    case screen
    case camera
    case microphone
    case systemAudio
}

/// Finalization state of a logical media asset.  `open` does not imply the file is already
/// usable: it merely records that the writer was asked to write that monolithic asset.
public enum TrackChunkLifecycle: String, Codable, Equatable, Sendable {
    case open
    case finalized
    case failed
}

/// One logical media piece for recovery bookkeeping.
///
/// It is named a chunk so the on-disk schema can grow into rolling, independently playable
/// chunks later.  In journal version 1 every enabled track has exactly one `sequence == 0`
/// *monolithic* asset.  No code should infer a maximum data-loss window from this model
/// until the writer rotation implementation lands.
public struct TrackChunk: Codable, Equatable, Sendable {
    public var track: RecordingTrack
    public var file: String
    public var sequence: Int
    public var lifecycle: TrackChunkLifecycle
    /// Session-relative boundaries become populated by the future rolling writer.  They are
    /// intentionally absent for today's single open writer; absence never implies a playable
    /// or recoverable media file.
    public var sessionStartSeconds: Double?
    public var sessionEndSeconds: Double?
    public var byteCount: Int64?

    public init(track: RecordingTrack,
                file: String,
                sequence: Int = 0,
                lifecycle: TrackChunkLifecycle = .open,
                sessionStartSeconds: Double? = nil,
                sessionEndSeconds: Double? = nil,
                byteCount: Int64? = nil) {
        self.track = track
        self.file = file
        self.sequence = sequence
        self.lifecycle = lifecycle
        self.sessionStartSeconds = sessionStartSeconds
        self.sessionEndSeconds = sessionEndSeconds
        self.byteCount = byteCount
    }
}

/// Single source of truth for converting independently playable track-local chunks back
/// into the project session clock.  Recovery and normal finalization must make the same
/// transformation; otherwise a track that started before/after the shared epoch silently
/// shifts on a recovered take.
enum TrackSessionTimeMapper {
    static func offset(trackStartHostTime: Double?, sessionStartHostTime: Double?) -> Double {
        guard let trackStartHostTime, let sessionStartHostTime else { return 0 }
        return trackStartHostTime - sessionStartHostTime
    }

    static func sessionTimes(localStart: Double, localEnd: Double,
                             trackStartHostTime: Double?, sessionStartHostTime: Double?) -> (start: Double, end: Double) {
        let offset = offset(trackStartHostTime: trackStartHostTime, sessionStartHostTime: sessionStartHostTime)
        return (localStart + offset, localEnd + offset)
    }
}

/// A non-finalized project discovered on disk.  Corrupt journals are intentionally absent
/// from this list: one bad project must never block recovery of the rest of the library.
public struct RecoverableRecording: Equatable, Sendable {
    public var projectURL: URL
    public var journal: RecordingJournal

    public init(projectURL: URL, journal: RecordingJournal) {
        self.projectURL = projectURL
        self.journal = journal
    }
}
