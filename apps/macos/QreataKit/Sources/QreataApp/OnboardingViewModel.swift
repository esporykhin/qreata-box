import Foundation

/// Drives the onboarding permissions screen: tracks current state for every
/// permission kind and lets the user request/refresh them.
@MainActor
public final class OnboardingViewModel: ObservableObject {
    @Published public private(set) var states: [PermissionKind: PermissionState] = [:]

    private let permissions: PermissionsChecking

    public init(permissions: PermissionsChecking) {
        self.permissions = permissions
    }

    /// Reads current OS state for every permission kind.
    public func refresh() {
        var next: [PermissionKind: PermissionState] = [:]
        for kind in PermissionKind.allCases {
            next[kind] = permissions.state(of: kind)
        }
        states = next
    }

    /// Requests a permission and stores the resulting state.
    public func request(_ kind: PermissionKind) async {
        let result = await permissions.request(kind)
        states[kind] = result
    }

    public func openSettings(for kind: PermissionKind) {
        permissions.openSettings(for: kind)
    }

    /// Screen recording is the only required permission for the app to function;
    /// the rest are optional enhancements.
    public var requiredGranted: Bool {
        states[.screen] == .granted
    }
}
