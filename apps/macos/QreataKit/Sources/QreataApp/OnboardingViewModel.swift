import Foundation

/// Drives the onboarding permissions screen: tracks current state for every
/// permission kind and lets the user request/refresh them.
@MainActor
public final class OnboardingViewModel: ObservableObject {
    @Published public private(set) var states: [PermissionKind: PermissionState] = [:]
    /// Once the required screen permission has been observed granted, the first-run
    /// permissions screen is never shown again (`shouldShowOnboarding`) — even if a
    /// permission is later revoked in System Settings. Persisted so this holds across
    /// launches, not just within one run. `private(set)` + `@Published` so
    /// `shouldShowOnboarding` (a plain computed property reading it) still triggers
    /// SwiftUI updates in `LauncherView`.
    @Published public private(set) var hasCompletedOnce: Bool

    private let permissions: PermissionsChecking
    private let defaults: UserDefaults
    private static let completedDefaultsKey = "onboarding.hasCompletedOnce"

    /// Permission kinds shown as cards on the first-run screen, in Tella's card order —
    /// camera, microphone, screen recording. `.accessibility` isn't a card here.
    public static let onboardingKinds: [PermissionKind] = [.camera, .microphone, .screen]

    public init(permissions: PermissionsChecking, defaults: UserDefaults = .standard) {
        self.permissions = permissions
        self.defaults = defaults
        self.hasCompletedOnce = defaults.bool(forKey: Self.completedDefaultsKey)
    }

    /// Reads current OS state for every permission kind, and latches completion as soon
    /// as screen recording is available. Camera and microphone remain optional: their
    /// prompts belong to the corresponding recorder toggles, not the app entrance gate.
    public func refresh() {
        var next: [PermissionKind: PermissionState] = [:]
        for kind in PermissionKind.allCases {
            next[kind] = permissions.state(of: kind)
        }
        states = next
        if !hasCompletedOnce, next[.screen] == .granted {
            hasCompletedOnce = true
            defaults.set(true, forKey: Self.completedDefaultsKey)
        }
    }

    /// Whether every onboarding-card permission is currently granted — drives each
    /// card's live checkmark state, independent of the sticky `hasCompletedOnce` latch.
    public var allOnboardingGranted: Bool {
        Self.onboardingKinds.allSatisfy { states[$0] == .granted }
    }

    /// The launcher's top-level state machine: screen capture is the only mandatory
    /// capability. Optional camera/mic denial never blocks screen-only recording.
    public var shouldShowOnboarding: Bool {
        !hasCompletedOnce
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
