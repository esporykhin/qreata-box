import XCTest
@testable import QreataApp

@MainActor
private final class FakePermissionsChecking: PermissionsChecking {
    var states: [PermissionKind: PermissionState] = [
        .screen: .denied,
        .camera: .denied,
        .microphone: .denied,
        .accessibility: .denied
    ]
    var requestResults: [PermissionKind: PermissionState] = [:]
    var requestedKinds: [PermissionKind] = []
    var openedSettingsFor: [PermissionKind] = []

    nonisolated func state(of kind: PermissionKind) -> PermissionState {
        MainActor.assumeIsolated { states[kind] ?? .notDetermined }
    }

    nonisolated func request(_ kind: PermissionKind) async -> PermissionState {
        await MainActor.run {
            requestedKinds.append(kind)
            let result = requestResults[kind] ?? .granted
            states[kind] = result
            return result
        }
    }

    nonisolated func openSettings(for kind: PermissionKind) {
        MainActor.assumeIsolated { openedSettingsFor.append(kind) }
    }
}

@MainActor
final class OnboardingViewModelTests: XCTestCase {
    func test_refresh_populatesAllFourPermissionKinds() {
        let fake = FakePermissionsChecking()
        fake.states = [
            .screen: .granted,
            .camera: .denied,
            .microphone: .notDetermined,
            .accessibility: .denied
        ]
        let sut = OnboardingViewModel(permissions: fake)

        sut.refresh()

        XCTAssertEqual(sut.states.count, 4)
        XCTAssertEqual(sut.states[.screen], .granted)
        XCTAssertEqual(sut.states[.camera], .denied)
        XCTAssertEqual(sut.states[.microphone], .notDetermined)
        XCTAssertEqual(sut.states[.accessibility], .denied)
    }

    func test_refresh_withEmptyStates_beforeAnyRefresh_isEmpty() {
        let fake = FakePermissionsChecking()
        let sut = OnboardingViewModel(permissions: fake)

        XCTAssertTrue(sut.states.isEmpty)
    }

    func test_request_updatesStateForRequestedKind() async {
        let fake = FakePermissionsChecking()
        fake.requestResults = [.camera: .granted]
        let sut = OnboardingViewModel(permissions: fake)
        sut.refresh()

        await sut.request(.camera)

        XCTAssertEqual(sut.states[.camera], .granted)
        XCTAssertEqual(fake.requestedKinds, [.camera])
    }

    func test_request_whenDenied_reflectsDeniedState() async {
        let fake = FakePermissionsChecking()
        fake.requestResults = [.microphone: .denied]
        let sut = OnboardingViewModel(permissions: fake)
        sut.refresh()

        await sut.request(.microphone)

        XCTAssertEqual(sut.states[.microphone], .denied)
    }

    func test_requiredGranted_isTrue_onlyWhenScreenGranted() {
        let fake = FakePermissionsChecking()
        fake.states = [
            .screen: .granted,
            .camera: .denied,
            .microphone: .denied,
            .accessibility: .denied
        ]
        let sut = OnboardingViewModel(permissions: fake)
        sut.refresh()

        XCTAssertTrue(sut.requiredGranted)
    }

    func test_requiredGranted_isFalse_whenScreenNotGranted() {
        let fake = FakePermissionsChecking()
        fake.states = [
            .screen: .denied,
            .camera: .granted,
            .microphone: .granted,
            .accessibility: .granted
        ]
        let sut = OnboardingViewModel(permissions: fake)
        sut.refresh()

        XCTAssertFalse(sut.requiredGranted)
    }

    func test_requiredGranted_isFalse_beforeRefresh() {
        let fake = FakePermissionsChecking()
        let sut = OnboardingViewModel(permissions: fake)

        XCTAssertFalse(sut.requiredGranted)
    }

    func test_openSettings_delegatesToPermissionsChecking() {
        let fake = FakePermissionsChecking()
        let sut = OnboardingViewModel(permissions: fake)

        sut.openSettings(for: .accessibility)

        XCTAssertEqual(fake.openedSettingsFor, [.accessibility])
    }

    // MARK: - First-run onboarding state machine

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "OnboardingViewModelTests.\(UUID().uuidString)")!
    }

    func test_shouldShowOnboarding_isTrue_beforeAnyRefresh() {
        let sut = OnboardingViewModel(permissions: FakePermissionsChecking(), defaults: freshDefaults())

        XCTAssertTrue(sut.shouldShowOnboarding)
    }

    func test_optionalPermissionsDoNotBlockRecorderWhenScreenIsGranted() {
        let fake = FakePermissionsChecking()
        fake.states = [.screen: .granted, .camera: .granted, .microphone: .denied, .accessibility: .granted]
        let sut = OnboardingViewModel(permissions: fake, defaults: freshDefaults())
        sut.refresh()

        XCTAssertFalse(sut.allOnboardingGranted)
        XCTAssertFalse(sut.shouldShowOnboarding)
        XCTAssertTrue(sut.hasCompletedOnce)
    }

    func test_shouldShowOnboarding_becomesFalse_onceScreenIsGranted() {
        let fake = FakePermissionsChecking()
        fake.states = [.screen: .granted, .camera: .denied, .microphone: .notDetermined, .accessibility: .denied]
        let sut = OnboardingViewModel(permissions: fake, defaults: freshDefaults())

        sut.refresh()

        XCTAssertFalse(sut.allOnboardingGranted)
        XCTAssertFalse(sut.shouldShowOnboarding)
        XCTAssertTrue(sut.hasCompletedOnce)
    }

    func test_hasCompletedOnce_staysTrue_evenIfAPermissionIsLaterRevoked() {
        let fake = FakePermissionsChecking()
        fake.states = [.screen: .granted, .camera: .denied, .microphone: .denied, .accessibility: .denied]
        let sut = OnboardingViewModel(permissions: fake, defaults: freshDefaults())
        sut.refresh()
        XCTAssertFalse(sut.shouldShowOnboarding)

        fake.states[.screen] = .denied
        sut.refresh()

        XCTAssertFalse(sut.shouldShowOnboarding)
        XCTAssertFalse(sut.requiredGranted)
    }

    func test_hasCompletedOnce_persistsAcrossInstances_viaSharedDefaults() {
        let defaults = freshDefaults()
        let fake = FakePermissionsChecking()
        fake.states = [.screen: .granted, .camera: .denied, .microphone: .denied, .accessibility: .denied]
        let first = OnboardingViewModel(permissions: fake, defaults: defaults)
        first.refresh()
        XCTAssertTrue(first.hasCompletedOnce)

        let second = OnboardingViewModel(permissions: FakePermissionsChecking(), defaults: defaults)

        XCTAssertFalse(second.shouldShowOnboarding)
        XCTAssertTrue(second.hasCompletedOnce)
    }
}
