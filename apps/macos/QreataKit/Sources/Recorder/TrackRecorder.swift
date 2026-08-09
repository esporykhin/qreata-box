import Foundation

public enum RecordingError: Error, Equatable {
    case permissionDenied(String)
    case deviceUnavailable(String)
    case writerFailed(String)
}

/// Contract shared by live recorders (screen/camera/mic) and the session orchestrator.
/// `start` returns once the track is actually writing; `stop` finalizes the file.
public protocol TrackRecorder: AnyObject {
    func start(outputURL: URL) async throws
    func stop() async throws
}

public struct RecordedTrackResult: Equatable {
    public let file: String

    public init(file: String) {
        self.file = file
    }
}
