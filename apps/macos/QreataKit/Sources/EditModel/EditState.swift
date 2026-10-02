import Foundation

public struct EditSegment: Codable, Equatable, Identifiable {
    public var id: String
    public var start: Double
    public var end: Double
    public var speed: Double
    public var muted: Bool

    public init(id: String, start: Double, end: Double, speed: Double = 1, muted: Bool = false) {
        self.id = id
        self.start = start
        self.end = end
        self.speed = Self.clampedSpeed(speed)
        self.muted = muted
    }

    public var editedDuration: Double { (end - start) / Self.clampedSpeed(speed) }

    public static func clampedSpeed(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0.25), 4) : 1
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, speed, muted }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try values.decode(String.self, forKey: .id),
                  start: try values.decode(Double.self, forKey: .start),
                  end: try values.decode(Double.self, forKey: .end),
                  speed: try values.decodeIfPresent(Double.self, forKey: .speed) ?? 1,
                  muted: try values.decodeIfPresent(Bool.self, forKey: .muted) ?? false)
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

/// Virtual-background effect applied behind the camera bubble. `nil` on `CameraLayer`
/// means no effect (raw camera feed). Custom `Codable` so the wire format is a small,
/// explicit `{"kind": ...}` tagged union — see `CodingKeys`/`init(from:)` below.
public enum CameraBackgroundEffect: Equatable {
    case blur(intensity: Double)
    case color(hex: String)
}

extension CameraBackgroundEffect: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, intensity, hex
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        switch kind {
        case "blur":
            let intensity = try container.decode(Double.self, forKey: .intensity)
            self = .blur(intensity: intensity)
        case "color":
            let hex = try container.decode(String.self, forKey: .hex)
            self = .color(hex: hex)
        default:
            // Forward-compat: an unrecognized effect kind (e.g. written by a future
            // app version) is a decode error here, but `CameraLayer.init(from:)`
            // catches it and treats it as "no effect" rather than failing the whole
            // project load.
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container, debugDescription: "Unknown CameraBackgroundEffect kind: \(kind)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .blur(let intensity):
            try container.encode("blur", forKey: .kind)
            try container.encode(intensity, forKey: .intensity)
        case .color(let hex):
            try container.encode("color", forKey: .kind)
            try container.encode(hex, forKey: .hex)
        }
    }
}

public enum CameraLayout: String, Codable, CaseIterable {
    case overlay, left, right
}

/// A non-destructive camera layout override for one source-time fragment.
public struct CameraLayoutOverride: Codable, Equatable, Identifiable {
    public var id: String
    public var range: TimeRange
    public var layout: CameraLayout
    public var x: Double
    public var y: Double
    public var size: Double
    public var aspectRatio: Double
    public var columnWidth: Double

    public init(id: String = UUID().uuidString, range: TimeRange,
                layout: CameraLayout, x: Double, y: Double, size: Double,
                aspectRatio: Double = 1, columnWidth: Double = 25) {
        self.id = id
        self.range = range
        self.layout = layout
        self.x = x
        self.y = y
        self.size = size
        self.aspectRatio = aspectRatio
        self.columnWidth = columnWidth
    }
}

public struct CameraLayer: Equatable {
    public var layout: CameraLayout
    public var aspectRatio: Double
    public var columnWidth: Double
    public var enabled: Bool
    public var shape: CameraShape
    public var x: Double
    public var y: Double
    public var size: Double
    public var hiddenRanges: [TimeRange]
    public var layoutOverrides: [CameraLayoutOverride]
    /// `nil` = raw camera feed (no virtual background).
    public var background: CameraBackgroundEffect?

    public init(enabled: Bool, shape: CameraShape, x: Double, y: Double,
                size: Double, hiddenRanges: [TimeRange], background: CameraBackgroundEffect? = nil,
                layout: CameraLayout = .overlay, aspectRatio: Double = 1, columnWidth: Double = 25,
                layoutOverrides: [CameraLayoutOverride] = []) {
        self.layout = layout
        self.aspectRatio = aspectRatio
        self.columnWidth = columnWidth
        self.enabled = enabled
        self.shape = shape
        self.x = x
        self.y = y
        self.size = size
        self.hiddenRanges = hiddenRanges
        self.layoutOverrides = layoutOverrides
        self.background = background
    }
}

extension CameraLayer: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabled, shape, x, y, size, hiddenRanges, background, layout, aspectRatio, columnWidth, layoutOverrides
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        layout = (try? container.decode(CameraLayout.self, forKey: .layout)) ?? .overlay
        aspectRatio = try container.decodeIfPresent(Double.self, forKey: .aspectRatio) ?? 1
        columnWidth = try container.decodeIfPresent(Double.self, forKey: .columnWidth) ?? 25
        enabled = try container.decode(Bool.self, forKey: .enabled)
        shape = try container.decode(CameraShape.self, forKey: .shape)
        x = try container.decode(Double.self, forKey: .x)
        y = try container.decode(Double.self, forKey: .y)
        size = try container.decode(Double.self, forKey: .size)
        hiddenRanges = try container.decode([TimeRange].self, forKey: .hiddenRanges)
        layoutOverrides = try container.decodeIfPresent([CameraLayoutOverride].self, forKey: .layoutOverrides) ?? []
        // Both "key absent" (old project files, pre-dating this field) and "key present
        // but unrecognized `kind`" (a newer app version's effect this build doesn't know
        // about) degrade to `nil` — see `CameraBackgroundEffect.init(from:)`.
        background = try? container.decodeIfPresent(CameraBackgroundEffect.self, forKey: .background)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(layout, forKey: .layout)
        try container.encode(aspectRatio, forKey: .aspectRatio)
        try container.encode(columnWidth, forKey: .columnWidth)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(shape, forKey: .shape)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
        try container.encode(size, forKey: .size)
        try container.encode(hiddenRanges, forKey: .hiddenRanges)
        try container.encode(layoutOverrides, forKey: .layoutOverrides)
        try container.encodeIfPresent(background, forKey: .background)
    }
}

/// Settings for the recorded-cursor overlay (drawn from `cursor.json`'s `CursorTimeline`,
/// which has always been recorded — see `SessionHandleLive`'s 60Hz polling — but never
/// rendered until now). `nil` on `EditState.cursorLayer` means "not customized yet", NOT
/// "hidden" — see `CursorLayerLogic.effective(_:)` for the opt-out default this drives.
public struct CursorLayer: Codable, Equatable {
    public var enabled: Bool
    public var size: Double
    public var clickHighlight: Bool
    /// When enabled, the editor maintains automatically-generated zoom regions around
    /// recorded mouse-down events. Kept on the cursor layer because it is a cursor-driven
    /// presentation choice, even though the generated regions live in `zoomRegions`.
    public var autoZoomOnClicks: Bool

    public init(enabled: Bool = true, size: Double = 1.0, clickHighlight: Bool = true,
                autoZoomOnClicks: Bool = false) {
        self.enabled = enabled
        self.size = size
        self.clickHighlight = clickHighlight
        self.autoZoomOnClicks = autoZoomOnClicks
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, size, clickHighlight, autoZoomOnClicks
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        size = try container.decodeIfPresent(Double.self, forKey: .size) ?? 1
        clickHighlight = try container.decodeIfPresent(Bool.self, forKey: .clickHighlight) ?? true
        autoZoomOnClicks = try container.decodeIfPresent(Bool.self, forKey: .autoZoomOnClicks) ?? false
    }
}

/// Non-destructive editor controls for the two independently recorded audio sources.
/// Values are linear AVFoundation gains: `1` is the recorded level, `0` is silence and
/// `2` provides up to +6 dB of make-up gain. The optional field on `EditState` keeps old
/// project files source-compatible; `effective(_:)` supplies neutral defaults.
public struct AudioMixState: Codable, Equatable {
    public var systemGain: Double
    public var microphoneGain: Double
    public var systemMuted: Bool
    public var microphoneMuted: Bool

    public init(systemGain: Double = 1, microphoneGain: Double = 1,
                systemMuted: Bool = false, microphoneMuted: Bool = false) {
        self.systemGain = systemGain
        self.microphoneGain = microphoneGain
        self.systemMuted = systemMuted
        self.microphoneMuted = microphoneMuted
    }

    public static func effective(_ stored: AudioMixState?) -> AudioMixState {
        var value = stored ?? AudioMixState()
        value.systemGain = min(max(value.systemGain.isFinite ? value.systemGain : 1, 0), 2)
        value.microphoneGain = min(max(value.microphoneGain.isFinite ? value.microphoneGain : 1, 0), 2)
        return value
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
    /// Additive/optional exactly like `cameraLayer` — old project files (written before
    /// this field existed) decode it as `nil` for free via `Codable`'s synthesized
    /// `init(from:)` (no custom `CodingKeys`/decoder needed here, unlike `CameraLayer`,
    /// since `CursorLayer` has no similarly-tricky nested tagged-union field).
    public var cursorLayer: CursorLayer?
    /// `nil` in projects created before independent audio controls were introduced.
    public var audioMix: AudioMixState?
    /// Whether recognized speech is burned into preview/export. Missing keeps captions
    /// off for legacy projects; camera-only projects seed this to true.
    public var captionsEnabled: Bool?
    /// Source-time intervals whose screen image holds the preceding frame; audio continues.
    public var screenFreezeRanges: [TimeRange]?
    public var trackMediaEdits: [TrackMediaEdit]?
    public var privacyRegions: [PrivacyRegion]?
    public var updatedAt: String

    public init(version: Int, segments: [EditSegment], zoomRegions: [ZoomRegion],
                background: BackgroundState, videoPadding: Double,
                videoBorderRadius: Double, cameraLayer: CameraLayer? = nil,
                cursorLayer: CursorLayer? = nil,
                audioMix: AudioMixState? = nil,
                captionsEnabled: Bool? = nil,
                screenFreezeRanges: [TimeRange]? = nil,
                updatedAt: String) {
        self.version = version
        self.segments = segments
        self.zoomRegions = zoomRegions
        self.background = background
        self.videoPadding = videoPadding
        self.videoBorderRadius = videoBorderRadius
        self.cameraLayer = cameraLayer
        self.cursorLayer = cursorLayer
        self.audioMix = audioMix
        self.captionsEnabled = captionsEnabled
        self.screenFreezeRanges = screenFreezeRanges
        self.trackMediaEdits = nil
        self.privacyRegions = nil
        self.updatedAt = updatedAt
    }
}

extension EditState {
    /// Old transcript words no longer describe a replaced or silenced voice range.
    public func hasMicrophoneEdit(at time: Double) -> Bool {
        (trackMediaEdits ?? []).contains { $0.role == .microphone && time >= $0.range.start && time < $0.range.end }
    }

    /// Match cursor and zoom to the held screen picture, while sound and captions advance.
    public func screenImageTime(at time: Double, fps: Int = 30) -> Double {
        var merged: [TimeRange] = []
        for range in (screenFreezeRanges ?? []).sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, range.start <= last.end {
                merged[merged.count - 1].end = max(last.end, range.end)
            } else { merged.append(range) }
        }
        let heldTime = merged.first(where: { time >= $0.start && time < $0.end })
            .map { max(0, $0.start - 1 / Double(max(1, fps))) } ?? time
        if let edit = (trackMediaEdits ?? []).last(where: {
            $0.role == .screen && heldTime >= $0.range.start && heldTime < $0.range.end
        }), let sourceStart = edit.sourceStart {
            return sourceStart + heldTime - edit.range.start
        }
        return heldTime
    }

    /// `cameraLayer` lets a caller (`ProjectStore.create`, from a just-finished recording
    /// that had a virtual-background effect selected) seed the very first edit state with
    /// that camera layer already in place, instead of the editor's default (no camera
    /// layer until the user first touches the "Камера" section). `nil` (the default)
    /// preserves the prior behavior exactly.
    /// `cursorLayer` mirrors `cameraLayer`'s seeding contract — `nil` (the default)
    /// preserves the editor's own default (opt-out cursor visibility via
    /// `CursorLayerLogic.effective`, not a stored layer) exactly.
    public static func initial(duration: Double, now: String, cameraLayer: CameraLayer? = nil,
                               cursorLayer: CursorLayer? = nil,
                               captionsEnabled: Bool? = nil) -> EditState {
        EditState(
            version: 1,
            segments: [EditSegment(id: "s1", start: 0, end: duration)],
            zoomRegions: [],
            background: BackgroundState(type: .solid, color: "#0f172a",
                                        gradientFrom: nil, gradientTo: nil,
                                        gradientAngle: nil, blurAmount: nil, imageUrl: nil),
            videoPadding: 0,
            videoBorderRadius: 0,
            cameraLayer: cameraLayer,
            cursorLayer: cursorLayer,
            audioMix: nil,
            captionsEnabled: captionsEnabled,
            updatedAt: now)
    }
}
