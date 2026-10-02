import Foundation

public enum EditorTrackSelection: String, CaseIterable, Codable {
    case all, screen, microphone
}

/// A non-destructive replacement on one source-time lane. A missing source silences audio.
public struct TrackMediaEdit: Codable, Equatable, Identifiable {
    public var id: String
    public var role: MediaTrackRole
    public var range: TimeRange
    public var sourceStart: Double?
    public var relativeFile: String?

    public init(id: String = UUID().uuidString, role: MediaTrackRole, range: TimeRange,
                sourceStart: Double? = nil, relativeFile: String? = nil) {
        self.id = id
        self.role = role
        self.range = range
        self.sourceStart = sourceStart
        self.relativeFile = relativeFile
    }
}
