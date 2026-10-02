import Foundation
import Recorder

enum ActivePreflightStatus: Equatable, Sendable {
    case ready
    case warning
    case blocked
}

struct ActivePreflightItem: Identifiable, Equatable, Sendable {
    let track: CaptureTrack
    let status: ActivePreflightStatus
    let sampleCount: Int64
    let diagnosticDetail: String?

    var id: CaptureTrack { track }
}

enum ActivePreflightFailure: Equatable, Sendable {
    case diskSpace(CaptureDiskEstimate)
    case captureSource(CaptureTargetError)
    case startup

    init(error: Error) {
        if let error = error as? RecordingError {
            switch error {
            case .diskSpace(let estimate): self = .diskSpace(estimate); return
            case .captureTarget(let target): self = .captureSource(target); return
            default: break
            }
        }
        self = .startup
    }
}

struct ActivePreflightReport: Equatable, Sendable {
    let items: [ActivePreflightItem]
    var startupFailure: ActivePreflightFailure? = nil

    var canRecord: Bool { startupFailure == nil && !items.contains { $0.status == .blocked } }
}

/// Converts live capture observations into a recording gate. System audio is deliberately
/// non-blocking: macOS may emit no audio buffers while the selected applications are silent,
/// but the missing observation is still shown to the user instead of being called healthy.
enum ActivePreflightEvaluator {
    static func evaluate(expectedTracks: [CaptureTrack], snapshot: CaptureHealthSnapshot?,
                         startFailure: ActivePreflightFailure? = nil) -> ActivePreflightReport {
        // A session that never started has no evidence about individual devices.
        // Preserve its actual failure instead of claiming every stream is broken.
        if let startFailure { return ActivePreflightReport(items: [], startupFailure: startFailure) }
        return ActivePreflightReport(items: expectedTracks.map { track in
            guard let health = snapshot?.tracks.first(where: { $0.track == track }) else {
                return item(track: track, status: track == .systemAudio ? .warning : .blocked,
                            sampleCount: 0, detail: nil)
            }

            if !health.connected || health.status == .failed || health.status == .disconnected {
                return item(track: track, status: track == .systemAudio ? .warning : .blocked,
                            sampleCount: health.sampleCount, detail: health.failureMessage)
            }
            // A static ScreenCaptureKit source may legitimately emit `.idle` callbacks
            // without a complete frame. `lastSampleAt` is also updated by that transport
            // heartbeat, which proves the stream is alive even though its writer will open
            // only when content next changes. Camera and audio still require real samples.
            let hasLiveData = health.sampleCount > 0
                || (track == .screen && health.lastSampleAt != nil)
            guard hasLiveData else {
                return item(track: track, status: track == .systemAudio ? .warning : .blocked,
                            sampleCount: 0, detail: health.failureMessage)
            }
            return item(track: track, status: .ready, sampleCount: health.sampleCount, detail: nil)
        })
    }

    private static func item(track: CaptureTrack, status: ActivePreflightStatus,
                             sampleCount: Int64, detail: String?) -> ActivePreflightItem {
        ActivePreflightItem(track: track, status: status, sampleCount: sampleCount,
                            diagnosticDetail: detail)
    }
}

/// Requires a sustained post-start screen stall before asking ScreenCaptureKit to rebuild.
/// Startup is handled by active preflight; a stream which has never produced a frame must
/// not consume the runtime restart budget based on health's startup grace alone.
struct ScreenStallWatchdog: Equatable, Sendable {
    let requiredConsecutiveStaleTicks: Int
    private(set) var consecutiveStaleTicks = 0

    init(requiredConsecutiveStaleTicks: Int = 4) {
        self.requiredConsecutiveStaleTicks = max(1, requiredConsecutiveStaleTicks)
    }

    mutating func observe(_ snapshot: CaptureHealthSnapshot) -> Bool {
        guard let screen = snapshot.tracks.first(where: { $0.track == .screen }),
              screen.sampleCount > 0, screen.status == .stale else {
            consecutiveStaleTicks = 0
            return false
        }
        consecutiveStaleTicks += 1
        guard consecutiveStaleTicks >= requiredConsecutiveStaleTicks else { return false }
        consecutiveStaleTicks = 0
        return true
    }
}
