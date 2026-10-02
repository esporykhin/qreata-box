import EditModel
import Foundation

public struct Dimensions: Equatable {
    public let width: Int
    public let height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
}

public enum QualityPreset: String, CaseIterable, Codable {
    case p720, p1080, p4k, native

    var targetHeight: Int? {
        switch self {
        case .p720: 720
        case .p1080: 1080
        case .p4k: 2160
        case .native: nil
        }
    }
}

public struct RecordingConfiguration: Equatable, Codable {
    public var mode: RecordingMode
    public var cameraCanvasFormat: CameraCanvasFormat
    public var preset: QualityPreset
    public var fps: Int
    public var captureCamera: Bool
    public var captureMic: Bool
    /// Virtual-background effect chosen for the camera bubble before recording started
    /// (`RecorderViewModel.cameraBackground`), or `nil` for the raw camera feed. Drives
    /// the live bubble compositor and becomes the recorded project's initial
    /// `cameraLayer.background` — see `SessionHandleLive.start()`. Meaningless when
    /// `captureCamera` is `false`.
    public var cameraBackground: CameraBackgroundEffect?
    /// Whether the recorded-cursor overlay should start enabled on the resulting project
    /// (`RecorderViewModel.cursorEnabled`, default `true`) — plumbed the same way as
    /// `cameraBackground`: `SessionHandleLive.start()` seeds `edit.json`'s initial
    /// `cursorLayer` from this, only when it's `false` (the default `true` needs no
    /// explicit layer — `CursorLayerLogic.effective(nil)` already reads as enabled).
    public var cursorEnabled: Bool
    /// The camera bubble's shape, chosen before recording (`RecorderViewModel.launcherShape
    /// .cameraShape` — the launcher's круг/квадрат/прямоугольник picker mapped onto this
    /// same `CameraShape` the editor's "Камера" panel uses). Plumbed the same way as
    /// `cameraBackground`/`cursorEnabled`: `SessionHandleLive.start()` seeds `edit.json`'s
    /// initial `cameraLayer.shape` from this, so a recording starts with the look the user
    /// picked in the launcher instead of always defaulting to `.circle`.
    public var cameraShape: CameraShape
    /// Exact screen source selected in the launcher. `nil` is retained only for settings
    /// created before source selection existed and resolves to the main display once.
    public var captureTarget: CaptureTarget?
    /// Persistent, additive privacy exclusions applied by the shared SCK filter factory.
    public var capturePrivacyPolicy: CapturePrivacyPolicy
    public var privacyRegions: [PrivacyRegion]?

    public static let audioBitrate = 128_000

    public init(preset: QualityPreset = .p1080, fps: Int = 30,
                mode: RecordingMode = .screen,
                cameraCanvasFormat: CameraCanvasFormat = .portrait,
                captureCamera: Bool = false, captureMic: Bool = false,
                cameraBackground: CameraBackgroundEffect? = nil, cursorEnabled: Bool = true,
                cameraShape: CameraShape = .circle,
                captureTarget: CaptureTarget? = nil,
                capturePrivacyPolicy: CapturePrivacyPolicy = .init(),
                privacyRegions: [PrivacyRegion]? = nil) {
        self.preset = preset; self.fps = fps
        self.mode = mode
        self.cameraCanvasFormat = cameraCanvasFormat
        self.captureCamera = captureCamera; self.captureMic = captureMic
        self.cameraBackground = cameraBackground
        self.cursorEnabled = cursorEnabled
        self.cameraShape = cameraShape
        self.captureTarget = captureTarget
        self.capturePrivacyPolicy = capturePrivacyPolicy
        self.privacyRegions = privacyRegions
    }

    public var videoBitrate: Int {
        switch preset {
        case .p720: 4_000_000
        case .p1080: 8_000_000
        case .p4k: 16_000_000
        case .native: 10_000_000
        }
    }

    public func dimensions(nativeWidth: Int, nativeHeight: Int,
                           scaleFactor: Double) -> Dimensions {
        guard let targetHeight = preset.targetHeight else {
            let scale = min(scaleFactor, 2)
            return Dimensions(width: even(Double(nativeWidth) * scale),
                              height: even(Double(nativeHeight) * scale))
        }
        let width = Double(nativeWidth) * Double(targetHeight) / Double(nativeHeight)
        return Dimensions(width: even(width), height: targetHeight)
    }

    private func even(_ value: Double) -> Int { Int(value) / 2 * 2 }

    public var cameraOnlyDimensions: Dimensions {
        let shortSide: Int
        switch preset {
        case .p720: shortSide = 720
        case .p1080, .native: shortSide = 1080
        case .p4k: shortSide = 2160
        }
        switch cameraCanvasFormat {
        case .landscape: return Dimensions(width: shortSide * 16 / 9 / 2 * 2, height: shortSide)
        case .portrait: return Dimensions(width: shortSide, height: shortSide * 16 / 9 / 2 * 2)
        case .square: return Dimensions(width: shortSide, height: shortSide)
        }
    }
}
