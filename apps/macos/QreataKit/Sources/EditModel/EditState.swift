import Foundation

public struct EditSegment: Codable, Equatable, Identifiable {
    public var id: String
    public var start: Double
    public var end: Double

    public init(id: String, start: Double, end: Double) {
        self.id = id
        self.start = start
        self.end = end
    }
}

public struct ZoomRegion: Codable, Equatable, Identifiable {
    public var id: String
    public var startTime: Double
    public var endTime: Double
    public var zoom: Double
    public var x: Double
    public var y: Double
    public var easeIn: Double
    public var easeOut: Double

    public init(id: String, startTime: Double, endTime: Double, zoom: Double,
                x: Double, y: Double, easeIn: Double, easeOut: Double) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.zoom = zoom
        self.x = x
        self.y = y
        self.easeIn = easeIn
        self.easeOut = easeOut
    }
}

public enum BackgroundType: String, Codable {
    case solid, gradient, blur, image
}

public struct BackgroundState: Codable, Equatable {
    public var type: BackgroundType
    public var color: String?
    public var gradientFrom: String?
    public var gradientTo: String?
    public var gradientAngle: Double?
    public var blurAmount: Double?
    public var imageUrl: String?

    public init(type: BackgroundType, color: String? = nil,
                gradientFrom: String? = nil, gradientTo: String? = nil,
                gradientAngle: Double? = nil, blurAmount: Double? = nil,
                imageUrl: String? = nil) {
        self.type = type
        self.color = color
        self.gradientFrom = gradientFrom
        self.gradientTo = gradientTo
        self.gradientAngle = gradientAngle
        self.blurAmount = blurAmount
        self.imageUrl = imageUrl
    }
}

public enum CameraShape: String, Codable {
    case circle, rounded, square
}

public struct TimeRange: Codable, Equatable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

public struct CameraLayer: Codable, Equatable {
    public var enabled: Bool
    public var shape: CameraShape
    public var x: Double
    public var y: Double
    public var size: Double
    public var hiddenRanges: [TimeRange]

    public init(enabled: Bool, shape: CameraShape, x: Double, y: Double,
                size: Double, hiddenRanges: [TimeRange]) {
        self.enabled = enabled
        self.shape = shape
        self.x = x
        self.y = y
        self.size = size
        self.hiddenRanges = hiddenRanges
    }
}

public struct EditState: Codable, Equatable {
    public var version: Int
    public var segments: [EditSegment]
    public var zoomRegions: [ZoomRegion]
    public var background: BackgroundState
    public var videoPadding: Double
    public var videoBorderRadius: Double
    public var cameraLayer: CameraLayer?
    public var updatedAt: String

    public init(version: Int, segments: [EditSegment], zoomRegions: [ZoomRegion],
                background: BackgroundState, videoPadding: Double,
                videoBorderRadius: Double, cameraLayer: CameraLayer? = nil,
                updatedAt: String) {
        self.version = version
        self.segments = segments
        self.zoomRegions = zoomRegions
        self.background = background
        self.videoPadding = videoPadding
        self.videoBorderRadius = videoBorderRadius
        self.cameraLayer = cameraLayer
        self.updatedAt = updatedAt
    }
}

extension EditState {
    public static func initial(duration: Double, now: String) -> EditState {
        EditState(
            version: 1,
            segments: [EditSegment(id: "s1", start: 0, end: duration)],
            zoomRegions: [],
            background: BackgroundState(type: .solid, color: "#0f172a",
                                        gradientFrom: nil, gradientTo: nil,
                                        gradientAngle: nil, blurAmount: nil, imageUrl: nil),
            videoPadding: 0,
            videoBorderRadius: 0,
            cameraLayer: nil,
            updatedAt: now)
    }
}
