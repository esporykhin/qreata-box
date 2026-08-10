import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation

/// Real implementation of `PermissionsChecking` backed by macOS system APIs.
/// Excluded from coverage requirements (see `Live` suffix convention) since it
/// wraps side-effecting system calls that cannot be exercised in unit tests.
public final class PermissionsServiceLive: PermissionsChecking {
    public init() {}

    public func state(of kind: PermissionKind) -> PermissionState {
        switch kind {
        case .screen:
            return CGPreflightScreenCaptureAccess() ? .granted : .denied
        case .camera:
            return Self.avState(for: .video)
        case .microphone:
            return Self.avState(for: .audio)
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .denied
        }
    }

    public func request(_ kind: PermissionKind) async -> PermissionState {
        switch kind {
        case .screen:
            _ = CGRequestScreenCaptureAccess()
            return state(of: .screen)
        case .camera:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            return granted ? .granted : .denied
        case .microphone:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            return granted ? .granted : .denied
        case .accessibility:
            openSettings(for: .accessibility)
            return state(of: .accessibility)
        }
    }

    public func openSettings(for kind: PermissionKind) {
        let urlString: String
        switch kind {
        case .screen:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .camera:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        case .microphone:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .accessibility:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        }
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    private static func avState(for mediaType: AVMediaType) -> PermissionState {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized:
            return .granted
        case .denied, .restricted:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }
}
