import Foundation
import AVFoundation

/// A capture device (camera or microphone) offered to the user for track selection.
public struct CaptureDevice: Identifiable, Equatable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Live enumeration of available cameras/microphones via `AVCaptureDevice.DiscoverySession`.
/// Thin IO wrapper — not unit-tested (no fake seam for `AVCaptureDevice`); `CaptureDevice`
/// itself is covered by an `Equatable` test.
public enum DeviceCatalog {
    public static func cameras() -> [CaptureDevice] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified)
        return session.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    public static func microphones() -> [CaptureDevice] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone],
            mediaType: .audio,
            position: .unspecified)
        return session.devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName) }
    }
}
