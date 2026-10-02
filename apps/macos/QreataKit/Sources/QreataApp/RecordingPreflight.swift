import Foundation
import Recorder

enum RecordingPreflightCheck: String, CaseIterable, Identifiable, Sendable {
    case screenPermission
    case cameraPermission
    case microphonePermission
    case captureSource
    case diskSpace
    case focusMode

    var id: String { rawValue }
}

enum RecordingPreflightStatus: Equatable, Sendable {
    case ready
    case warning
    case blocked
}

struct RecordingPreflightItem: Identifiable, Equatable, Sendable {
    let check: RecordingPreflightCheck
    let status: RecordingPreflightStatus
    let permission: PermissionKind?
    let sourceError: CaptureTargetError?
    let disk: CaptureDiskEstimate?

    var id: String { check.id }
}

struct RecordingPreflightReport: Equatable, Sendable {
    let items: [RecordingPreflightItem]
    var canRecord: Bool { !items.contains { $0.status == .blocked } }
}

enum RecordingPreflightEvaluator {
    static func evaluate(configuration: RecordingConfiguration,
                         destination: URL,
                         catalog: CaptureSourceCatalog,
                         permissionState: (PermissionKind) -> PermissionState,
                         ownApplicationBundleIdentifier: String?,
                         includeFocusReminder: Bool = true,
                         availableBytes: (URL) -> Int64? = CaptureDiskSafety.availableImportantUsageBytes) -> RecordingPreflightReport {
        var items: [RecordingPreflightItem] = []
        if configuration.mode == .screen {
            items.append(permissionItem(.screen, required: true, state: permissionState(.screen)))
        }
        if configuration.captureCamera {
            items.append(permissionItem(.camera, required: true, state: permissionState(.camera)))
        }
        if configuration.captureMic {
            items.append(permissionItem(.microphone, required: true, state: permissionState(.microphone)))
        }

        if configuration.mode == .cameraOnly {
            // There is no ScreenCaptureKit source in self-recording mode.
        } else if let target = configuration.captureTarget {
            do {
                _ = try CaptureTargetResolver.resolve(target, in: catalog,
                                                      privacy: configuration.capturePrivacyPolicy,
                                                      ownApplicationBundleIdentifier: ownApplicationBundleIdentifier)
                items.append(.init(check: .captureSource, status: .ready,
                                   permission: nil, sourceError: nil, disk: nil))
            } catch let error as CaptureTargetError {
                items.append(.init(check: .captureSource, status: .blocked,
                                   permission: nil, sourceError: error, disk: nil))
            } catch {
                items.append(.init(check: .captureSource, status: .blocked, permission: nil,
                                   sourceError: .catalogUnavailable(error.localizedDescription), disk: nil))
            }
        } else {
            items.append(.init(check: .captureSource, status: .blocked, permission: nil,
                               sourceError: .targetNotFound(.display), disk: nil))
        }

        let tracks: [CaptureTrack] = configuration.mode == .cameraOnly
            ? [.camera] + (configuration.captureMic ? [.microphone] : [])
            : [.screen, .systemAudio]
                + (configuration.captureCamera ? [.camera] : [])
            + (configuration.captureMic ? [.microphone] : [])
        do {
            let estimate = try CaptureDiskSafety.preflight(destination: destination, tracks: tracks,
                                                           policy: CaptureHealthPolicy(screenBitrate: configuration.videoBitrate,
                                                               cameraBitrate: configuration.captureCamera ? 10_000_000 : nil,
                                                               microphoneBitrate: configuration.captureMic ? RecordingConfiguration.audioBitrate : nil,
                                                               systemAudioBitrate: RecordingConfiguration.audioBitrate),
                                                           availableBytes: availableBytes)
            items.append(.init(check: .diskSpace,
                               status: estimate.status == .unknown ? .warning : .ready,
                               permission: nil, sourceError: nil, disk: estimate))
        } catch let RecordingError.diskSpace(estimate) {
            items.append(.init(check: .diskSpace, status: .blocked,
                               permission: nil, sourceError: nil, disk: estimate))
        } catch {
            items.append(.init(check: .diskSpace, status: .warning,
                               permission: nil, sourceError: nil, disk: nil))
        }
        if includeFocusReminder {
            items.append(.init(check: .focusMode, status: .warning,
                               permission: nil, sourceError: nil, disk: nil))
        }
        return RecordingPreflightReport(items: items)
    }

    private static func permissionItem(_ permission: PermissionKind, required: Bool,
                                       state: PermissionState) -> RecordingPreflightItem {
        RecordingPreflightItem(check: check(for: permission),
                               status: state == .granted ? .ready : (required ? .blocked : .warning),
                               permission: permission, sourceError: nil, disk: nil)
    }

    private static func check(for permission: PermissionKind) -> RecordingPreflightCheck {
        switch permission {
        case .screen, .accessibility: .screenPermission
        case .camera: .cameraPermission
        case .microphone: .microphonePermission
        }
    }
}
