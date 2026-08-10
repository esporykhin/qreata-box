import Foundation

/// Kinds of system permissions the onboarding flow cares about.
public enum PermissionKind: String, CaseIterable, Sendable {
    case screen
    case camera
    case microphone
    case accessibility
}

/// Current authorization state for a given permission.
public enum PermissionState: Equatable, Sendable {
    case granted
    case denied
    case notDetermined
}

/// Abstraction over the OS permission APIs so the onboarding view model can be tested
/// without touching real system state.
public protocol PermissionsChecking {
    func state(of kind: PermissionKind) -> PermissionState
    func request(_ kind: PermissionKind) async -> PermissionState
    func openSettings(for kind: PermissionKind)
}
