import Foundation

/// Coordinates belong to the screen source (top-left origin), before layout and zoom.
/// Times belong to the source timeline, so cuts/speed changes keep masks attached.
public struct PrivacyRegion: Codable, Equatable, Identifiable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable { case blur, solid }
    public var id: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var mode: Mode
    /// Blur radius in pixels at a source height of 1080.
    public var strength: Double
    public var start: Double
    public var end: Double?

    public init(id: String = UUID().uuidString, x: Double, y: Double, width: Double, height: Double,
                mode: Mode = .blur, strength: Double = 24, start: Double = 0, end: Double? = nil) {
        self.id = id; self.x = x; self.y = y; self.width = width; self.height = height
        self.mode = mode; self.strength = strength; self.start = start; self.end = end
    }

    public func isActive(at time: Double) -> Bool {
        time >= start && (end.map { time < $0 } ?? true)
    }
}
