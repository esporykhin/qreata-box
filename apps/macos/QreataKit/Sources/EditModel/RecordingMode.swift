/// The visual source that becomes the project's primary video track.
public enum RecordingMode: String, CaseIterable, Codable, Sendable {
    case screen
    case cameraOnly
}

/// Output canvas used by camera-only recordings.
public enum CameraCanvasFormat: String, CaseIterable, Codable, Sendable {
    case landscape
    case portrait
    case square
}
