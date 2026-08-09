import Foundation
import QuartzCore
import EditModel

public struct RecordingTracks {
    public let screen: TrackRecorder
    public let camera: TrackRecorder?
    public let mic: TrackRecorder?
    public init(screen: TrackRecorder, camera: TrackRecorder? = nil,
                mic: TrackRecorder? = nil) {
        self.screen = screen; self.camera = camera; self.mic = mic
    }
}

/// Orchestrates a multi-track recording: routes each `TrackRecorder` to its canonical
/// output file, tracks elapsed time via an injected clock, and assembles the
/// `.qreataproj` package on stop.
public final class RecordingSession {
    private let store: ProjectStore
    private let tracks: RecordingTracks
    private let configuration: RecordingConfiguration
    private let clock: () -> Double
    private let now: () -> String

    private var projectURL: URL?
    private var dimensions = Dimensions(width: 0, height: 0)
    private var startTime: Double?
    public var cursor = CursorEventAccumulator()

    public init(store: ProjectStore, tracks: RecordingTracks,
                configuration: RecordingConfiguration,
                clock: @escaping () -> Double = { CACurrentMediaTime() },
                now: @escaping () -> String = { ISO8601DateFormatter().string(from: Date()) }) {
        self.store = store; self.tracks = tracks
        self.configuration = configuration; self.clock = clock; self.now = now
    }

    public func elapsed() -> Double {
        guard let startTime else { return 0 }
        return clock() - startTime
    }

    public func start(projectURL: URL, dimensions: Dimensions) async throws {
        self.projectURL = projectURL
        self.dimensions = dimensions
        try FileManager.default.createDirectory(at: projectURL,
                                                withIntermediateDirectories: true)
        var started: [TrackRecorder] = []
        do {
            for (recorder, file) in activeTracks() {
                try await recorder.start(outputURL: projectURL.appendingPathComponent(file))
                started.append(recorder)
            }
        } catch {
            for recorder in started.reversed() { try? await recorder.stop() }
            throw error
        }
        // Measured after every track has actually started writing, so slow-to-initialize
        // recorders (SCK stream setup, camera session configuration) don't get counted into
        // the recording's elapsed duration or shift cursor timestamps relative to the media.
        startTime = clock()
    }

    public func stop() async throws -> URL {
        guard let projectURL else { throw RecordingError.writerFailed("not started") }
        let duration = elapsed()
        try await stopTracks(swallowErrors: false)
        let manifest = ProjectManifest.standard(
            duration: duration, width: dimensions.width, height: dimensions.height,
            fps: configuration.fps, hasCamera: tracks.camera != nil,
            hasMic: tracks.mic != nil, hasCursor: true, now: now(),
            screenStartHostTime: tracks.screen.startedAtHostTime,
            cameraStartHostTime: tracks.camera?.startedAtHostTime,
            micStartHostTime: tracks.mic?.startedAtHostTime,
            sessionStartHostTime: startTime)
        try store.create(at: projectURL, manifest: manifest)
        try store.saveCursorTimeline(cursor.timeline, to: projectURL)
        return projectURL
    }

    /// Aborts an in-progress recording: stops the tracks (best-effort — errors are swallowed
    /// since there's nothing useful to surface once the caller has decided to discard the
    /// recording) and removes the partial project directory instead of assembling a manifest.
    public func cancel() async {
        try? await stopTracks(swallowErrors: true)
        if let projectURL {
            try? FileManager.default.removeItem(at: projectURL)
        }
        projectURL = nil
        startTime = nil
    }

    /// Shared by `stop()` (must surface a track's stop failure) and `cancel()` (best-effort —
    /// errors don't matter once the recording is being discarded).
    private func stopTracks(swallowErrors: Bool) async throws {
        for (recorder, _) in activeTracks().reversed() {
            if swallowErrors {
                try? await recorder.stop()
            } else {
                try await recorder.stop()
            }
        }
    }

    private func activeTracks() -> [(TrackRecorder, String)] {
        var list: [(TrackRecorder, String)] = [(tracks.screen, "screen.mp4")]
        if let camera = tracks.camera { list.append((camera, "camera.mp4")) }
        if let mic = tracks.mic { list.append((mic, "mic.m4a")) }
        return list
    }
}
