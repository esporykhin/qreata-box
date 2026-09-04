import EditModel
import Foundation

/// Per-track "head start" (in seconds) that converts a session-time position into that
/// track's own file time: `fileTime = sessionTime + leadIn`. See the timebase canon in
/// `PlayerController.swift` (`QreataApp` target) — `leadIn = sessionStartHostTime -
/// trackStartHostTime`, and is `0` whenever the manifest lacks the anchors needed to
/// compute it (older projects). `leadIn` can be negative; only the final file time is
/// clamped to `>= 0`, never `leadIn` itself.
public struct TrackLeadIns: Equatable {
    public let screen: Double
    public let camera: Double
    public let mic: Double

    public init(manifest: ProjectManifest) {
        self.screen = Self.leadIn(sessionStart: manifest.sessionStartHostTime,
                                   trackStart: manifest.screenStartHostTime)
        self.camera = Self.leadIn(sessionStart: manifest.sessionStartHostTime,
                                   trackStart: manifest.cameraStartHostTime)
        self.mic = Self.leadIn(sessionStart: manifest.sessionStartHostTime,
                                trackStart: manifest.micStartHostTime)
    }

    public init(screen: Double, camera: Double, mic: Double) {
        self.screen = screen
        self.camera = camera
        self.mic = mic
    }

    private static func leadIn(sessionStart: Double?, trackStart: Double?) -> Double {
        guard let sessionStart, let trackStart else { return 0 }
        return sessionStart - trackStart
    }
}

/// The range of a single edited segment to read from a track's file, in that track's own
/// file-time coordinate space (already shifted by the track's lead-in and clamped to
/// `>= 0`). `fileEnd == fileStart` is a valid, empty range (the segment has no
/// corresponding content on this track — e.g. it was clamped away entirely) and callers
/// should simply skip it rather than treat it as an error.
public struct SegmentReadRange: Equatable {
    public let segmentID: String
    public let fileStart: Double
    public let fileEnd: Double
}

/// A single output frame: what session-time source frame to sample to produce the frame
/// at `outputTime` in the exported (edited-timescale) video.
public struct FrameSpec: Equatable {
    public let outputTime: Double
    public let sourceTime: Double
}

/// The complete, pure export plan for one render: the output frame schedule and, per
/// track, the file-time ranges to read for each edited segment. Computing this requires
/// no I/O and is fully driven by `EditState` + `ProjectManifest`, so it is exhaustively
/// unit-testable; the live render loop (Task 2+) is a thin consumer.
public struct RenderPlan: Equatable {
    public let width: Int
    public let height: Int
    public let fps: Int
    public let videoBitrate: Int
    public let primaryVideoFillsFrame: Bool
    public let editedDuration: Double
    public let frames: [FrameSpec]
    public let screenRanges: [SegmentReadRange]
    public let cameraRanges: [SegmentReadRange]
    public let micRanges: [SegmentReadRange]
    /// Ranges for a separately captured system-audio chunk track.  Empty means the
    /// legacy screen asset remains the system-audio source.
    public let systemAudioRanges: [SegmentReadRange]
    /// Only pre-chunk projects have audio embedded in `screen.mp4`.  A modern video-only
    /// screen timeline with no sealed system-audio chunks is intentionally silent, not a
    /// request to fall back and duplicate/nonexistent audio from the screen asset.
    public let usesLegacyEmbeddedScreenAudio: Bool
    /// Per-track lead-ins used to derive `screenRanges`/`cameraRanges`/`micRanges` from
    /// `manifest`. Exposed so a consumer sampling a *source* time (as opposed to the
    /// already-shifted-and-clamped ranges above) — e.g. `RenderLoopLive` turning a frame's
    /// `sourceTime` into each track's own file time — can apply the identical shift rather
    /// than recomputing it from the manifest itself.
    public let leadIns: TrackLeadIns
    /// Each edited segment's true duration (`segment.end - segment.start`), in the same
    /// order/indexing as `screenRanges`/`cameraRanges`/`micRanges`. This is the *edited*
    /// timeline's per-segment length — unlike a track's read-range length, it never shrinks
    /// under lead-in clamping, so it's what a consumer placing content on the output
    /// timeline (`AudioMixPlanner`) must advance by, regardless of how much of any one
    /// track's content survived the clamp for that segment.
    public let segmentDurations: [Double]
    /// Full source-track topology in session time.  It is empty for legacy single-file
    /// tracks; for chunked tracks it includes explicit `.gap` slices.  The live exporter
    /// consumes the same `TrackTimeResolver` through `MediaAssetBuilderLive`, while the
    /// editor's player uses it through `ScreenPlaybackAssetBuilder`.
    public let chunkTimelineSlices: [MediaTrackRole: [TrackTimelineSlice]]

    public init(state: EditState, manifest: ProjectManifest) {
        let width = Self.evenDown(manifest.width)
        let height = Self.evenDown(manifest.height)
        self.width = width
        self.height = height
        self.fps = manifest.fps
        self.videoBitrate = Self.bitrate(forHeight: height)
        self.primaryVideoFillsFrame = manifest.isCameraOnly

        let segments = state.segments
        let duration = Timeline.editedDuration(segments)
        self.editedDuration = duration

        let frameCount = Int((duration * Double(manifest.fps)).rounded(.up))
        self.frames = (0..<max(0, frameCount)).map { k in
            let outputTime = Double(k) / Double(manifest.fps)
            let sourceTime = Timeline.sourceTime(forEdited: outputTime, in: segments)
            return FrameSpec(outputTime: outputTime, sourceTime: sourceTime)
        }

        self.segmentDurations = segments.map { $0.end - $0.start }

        var leadIns = TrackLeadIns(manifest: manifest)
        // A chunk descriptor is already in session time, unlike legacy source-file time.
        // Its virtual AVComposition is placed directly at `sessionStart`, so applying
        // host-time lead-ins again would shift it twice.
        if manifest.hasChunkTimeline(for: .screen) {
            leadIns = TrackLeadIns(screen: 0, camera: leadIns.camera, mic: leadIns.mic)
        }
        if manifest.hasChunkTimeline(for: .camera) {
            leadIns = TrackLeadIns(screen: leadIns.screen, camera: 0, mic: leadIns.mic)
        }
        if manifest.hasChunkTimeline(for: .microphone) {
            leadIns = TrackLeadIns(screen: leadIns.screen, camera: leadIns.camera, mic: 0)
        }
        self.leadIns = leadIns
        self.screenRanges = Self.readRanges(segments: segments, leadIn: leadIns.screen)
        self.cameraRanges = (manifest.cameraFile != nil || manifest.hasChunkTimeline(for: .camera))
            ? Self.readRanges(segments: segments, leadIn: leadIns.camera)
            : []
        self.micRanges = (manifest.micFile != nil || manifest.hasChunkTimeline(for: .microphone))
            ? Self.readRanges(segments: segments, leadIn: leadIns.mic)
            : []
        self.systemAudioRanges = manifest.hasChunkTimeline(for: .systemAudio)
            ? Self.readRanges(segments: segments, leadIn: 0)
            : []
        self.usesLegacyEmbeddedScreenAudio = !manifest.hasChunkTimeline(for: .screen)
            && !manifest.hasChunkTimeline(for: .systemAudio)
        self.chunkTimelineSlices = Dictionary(uniqueKeysWithValues: MediaTrackRole.allCases.compactMap { role in
            guard manifest.hasChunkTimeline(for: role) else { return nil }
            return (role, TrackTimeResolver(manifest: manifest, role: role)
                .slices(in: 0..<max(0, manifest.durationSeconds)))
        })
    }

    /// Maps each edited segment to its file-time read range on a track with the given
    /// lead-in, clamping the resulting file time to `>= 0`. If the clamp consumes the
    /// entire range (both endpoints land at or before file time 0) the result is a valid,
    /// empty range (`fileStart == fileEnd == 0`) that callers skip.
    private static func readRanges(segments: [EditSegment], leadIn: Double) -> [SegmentReadRange] {
        segments.map { segment in
            let fileStart = max(0, segment.start + leadIn)
            let clampedRawEnd = max(0, segment.end + leadIn)
            let fileEnd = max(fileStart, clampedRawEnd)
            return SegmentReadRange(segmentID: segment.id, fileStart: fileStart, fileEnd: fileEnd)
        }
    }

    private static func evenDown(_ value: Int) -> Int {
        value - (value % 2)
    }

    public static func bitrate(forHeight height: Int) -> Int {
        switch height {
        case ...720: return 4_000_000
        case ...1080: return 8_000_000
        case ...2160: return 16_000_000
        default: return 10_000_000
        }
    }
}
