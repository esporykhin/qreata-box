import Foundation
import Recorder

/// Reuses a successful live source probe for a short period. Static permission/source/disk
/// checks still run on every click; this cache only avoids opening every capture device
/// twice before every recording when the exact configuration was just proven healthy.
struct RecordingPreflightFingerprint: Equatable {
    let configuration: RecordingConfiguration
    let cameraID: String?
    let microphoneID: String?
}

struct RecordingPreflightApprovalCache: Equatable {
    private(set) var approvedFingerprint: RecordingPreflightFingerprint?
    private(set) var approvedAt: Date?
    let validityInterval: TimeInterval

    init(validityInterval: TimeInterval = 15 * 60) {
        self.validityInterval = validityInterval
    }

    func isFresh(for fingerprint: RecordingPreflightFingerprint, now: Date) -> Bool {
        guard fingerprint == approvedFingerprint, let approvedAt else { return false }
        return now.timeIntervalSince(approvedAt) >= 0
            && now.timeIntervalSince(approvedAt) <= validityInterval
    }

    mutating func approve(_ fingerprint: RecordingPreflightFingerprint, at date: Date) {
        approvedFingerprint = fingerprint
        approvedAt = date
    }

    mutating func invalidate() {
        approvedFingerprint = nil
        approvedAt = nil
    }
}
