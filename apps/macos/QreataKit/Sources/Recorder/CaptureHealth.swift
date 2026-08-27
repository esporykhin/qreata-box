import Foundation

/// A source which is expected to produce samples during a recording.
///
/// Keeping this separate from `RecordingTrack` is intentional: a recorder can expose
/// system audio as an independent health stream even when an older project stores it
/// inside the screen movie.
public enum CaptureTrack: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case screen
    case camera
    case microphone
    case systemAudio
}

public enum CaptureHealthStatus: String, Codable, Equatable, Sendable {
    case starting
    case healthy
    case recovering
    case degraded
    case critical
    case stale
    case disconnected
    case failed
    case stopped
}

public enum CaptureHealthIssueSeverity: String, Codable, Equatable, Sendable {
    case warning
    case critical
}

public enum CaptureHealthIssueTransitionKind: String, Codable, Equatable, Sendable {
    case started
    case resolved
}

/// Stable identity is more useful to the UI than a new warning object every 500 ms.
/// `issueTransitions` in `CaptureHealthSnapshot` only contains changes to these IDs.
public struct CaptureHealthIssue: Codable, Equatable, Sendable {
    public let id: String
    public let severity: CaptureHealthIssueSeverity
    public let track: CaptureTrack?
    public let localizationKey: String
    public let context: CaptureHealthIssueContext
    public let diagnosticDetail: String?

    /// Kept as a compatibility/debugging projection. UI must use localizationKey and
    /// context rather than displaying this value directly.
    public var message: String { diagnosticDetail ?? localizationKey }

    public init(id: String, severity: CaptureHealthIssueSeverity,
                track: CaptureTrack? = nil, localizationKey: String,
                context: CaptureHealthIssueContext = .init(), diagnosticDetail: String? = nil) {
        self.id = id
        self.severity = severity
        self.track = track
        self.localizationKey = localizationKey
        self.context = context
        self.diagnosticDetail = diagnosticDetail
    }

    public init(id: String, severity: CaptureHealthIssueSeverity,
                track: CaptureTrack? = nil, message: String) {
        self.init(id: id, severity: severity, track: track,
                  localizationKey: "capture.health.legacy",
                  context: .init(), diagnosticDetail: message)
    }
}

/// Numeric/typed values for presentation. The Recorder target deliberately carries no
/// user-facing English text; localization happens in the app target.
public struct CaptureHealthIssueContext: Codable, Equatable, Sendable {
    public var seconds: Double?
    public var rate: Double?
    public var bytes: Int64?
    public var detail: String?

    public init(seconds: Double? = nil, rate: Double? = nil,
                bytes: Int64? = nil, detail: String? = nil) {
        self.seconds = seconds
        self.rate = rate
        self.bytes = bytes
        self.detail = detail
    }
}

public struct CaptureHealthIssueTransition: Codable, Equatable, Sendable {
    public let kind: CaptureHealthIssueTransitionKind
    public let issue: CaptureHealthIssue
    public let timestamp: TimeInterval

    public init(kind: CaptureHealthIssueTransitionKind, issue: CaptureHealthIssue,
                timestamp: TimeInterval) {
        self.kind = kind
        self.issue = issue
        self.timestamp = timestamp
    }
}

public struct TrackHealthSnapshot: Codable, Equatable, Sendable {
    public let track: CaptureTrack
    public let status: CaptureHealthStatus
    public let connected: Bool
    public let failureMessage: String?
    public let lastSampleAt: TimeInterval?
    public let sampleCount: Int64
    public let droppedSampleCount: Int64
    public let droppedSampleRate: Double
    public let bytesWritten: Int64
    /// Normalized RMS/peak level, depending on the audio meter implementation.
    /// `nil` is used for video tracks and when no meter value is available.
    public let audioLevel: Double?

    public init(track: CaptureTrack, status: CaptureHealthStatus = .healthy,
                connected: Bool = true, failureMessage: String? = nil,
                lastSampleAt: TimeInterval? = nil, sampleCount: Int64 = 0,
                droppedSampleCount: Int64 = 0, droppedSampleRate: Double = 0,
                audioLevel: Double? = nil, bytesWritten: Int64 = 0) {
        self.track = track
        self.status = status
        self.connected = connected
        self.failureMessage = failureMessage
        self.lastSampleAt = lastSampleAt
        self.sampleCount = sampleCount
        self.droppedSampleCount = droppedSampleCount
        self.droppedSampleRate = droppedSampleRate
        self.audioLevel = audioLevel
        self.bytesWritten = bytesWritten
    }
}

public enum CaptureDiskStatus: String, Codable, Equatable, Sendable {
    case unknown
    case healthy
    case warning
    case critical
}

public struct CaptureDiskEstimate: Codable, Equatable, Sendable {
    public let status: CaptureDiskStatus
    public let freeBytes: Int64?
    public let estimatedBytesPerSecond: Double
    public let estimatedSecondsRemaining: Double?
    public let expectedBytesPerSecond: Double
    public let remainingBytes: Int64?

    public init(status: CaptureDiskStatus = .unknown, freeBytes: Int64? = nil,
                estimatedBytesPerSecond: Double = 0,
                estimatedSecondsRemaining: Double? = nil,
                expectedBytesPerSecond: Double? = nil,
                remainingBytes: Int64? = nil) {
        self.status = status
        self.freeBytes = freeBytes
        self.estimatedBytesPerSecond = estimatedBytesPerSecond
        self.estimatedSecondsRemaining = estimatedSecondsRemaining
        self.expectedBytesPerSecond = expectedBytesPerSecond ?? estimatedBytesPerSecond
        self.remainingBytes = remainingBytes ?? freeBytes
    }
}

/// Thresholds and bitrate assumptions used by `CaptureHealthMonitor`.
/// Bitrates are bits per second, matching AVFoundation/VideoToolbox terminology.
public struct CaptureHealthPolicy: Codable, Equatable, Sendable {
    public var tickInterval: TimeInterval
    public var staleAfter: TimeInterval
    public var startupGrace: TimeInterval
    public var degradedDroppedRate: Double
    public var criticalDroppedRate: Double
    public var droppedRateWindow: TimeInterval
    public var diskWarningSeconds: TimeInterval
    public var diskCriticalSeconds: TimeInterval
    public var diskReserveBytes: Int64
    /// Critical when free space reaches either this cap or the configured critical
    /// duration, whichever is lower. Defaults to min(2 GiB, 2 minutes of bitrate).
    public var diskCriticalFreeBytesCap: Int64
    public var diskCriticalMinimumSeconds: TimeInterval
    public var screenBitrate: Int
    public var cameraBitrate: Int?
    public var microphoneBitrate: Int?
    public var systemAudioBitrate: Int?

    public init(tickInterval: TimeInterval = 0.5, staleAfter: TimeInterval = 2,
                startupGrace: TimeInterval = 10,
                degradedDroppedRate: Double = 0.01, criticalDroppedRate: Double = 0.05,
                droppedRateWindow: TimeInterval = 5,
                diskWarningSeconds: TimeInterval = 120,
                diskCriticalSeconds: TimeInterval = 30,
                diskReserveBytes: Int64 = 256 * 1024 * 1024,
                diskCriticalFreeBytesCap: Int64 = 2 * 1024 * 1024 * 1024,
                diskCriticalMinimumSeconds: TimeInterval = 120,
                screenBitrate: Int = 8_000_000, cameraBitrate: Int? = nil,
                microphoneBitrate: Int? = nil, systemAudioBitrate: Int? = nil) {
        self.tickInterval = tickInterval
        self.staleAfter = staleAfter
        self.startupGrace = startupGrace
        self.degradedDroppedRate = degradedDroppedRate
        self.criticalDroppedRate = criticalDroppedRate
        self.droppedRateWindow = droppedRateWindow
        self.diskWarningSeconds = diskWarningSeconds
        self.diskCriticalSeconds = diskCriticalSeconds
        self.diskReserveBytes = diskReserveBytes
        self.diskCriticalFreeBytesCap = diskCriticalFreeBytesCap
        self.diskCriticalMinimumSeconds = diskCriticalMinimumSeconds
        self.screenBitrate = screenBitrate
        self.cameraBitrate = cameraBitrate
        self.microphoneBitrate = microphoneBitrate
        self.systemAudioBitrate = systemAudioBitrate
    }

    public func estimatedBytesPerSecond(for tracks: Set<CaptureTrack>) -> Double {
        var bits = tracks.contains(.screen) ? screenBitrate : 0
        if tracks.contains(.camera) { bits += cameraBitrate ?? 0 }
        if tracks.contains(.microphone) { bits += microphoneBitrate ?? 0 }
        if tracks.contains(.systemAudio) { bits += systemAudioBitrate ?? 0 }
        return Double(max(bits, 0)) / 8
    }
}

public struct CaptureHealthSnapshot: Codable, Equatable, Sendable {
    public let timestamp: TimeInterval
    public let status: CaptureHealthStatus
    public let tracks: [TrackHealthSnapshot]
    public let disk: CaptureDiskEstimate
    public let issues: [CaptureHealthIssue]
    public let issueTransitions: [CaptureHealthIssueTransition]

    public init(timestamp: TimeInterval, status: CaptureHealthStatus,
                tracks: [TrackHealthSnapshot],
                disk: CaptureDiskEstimate = .init(),
                issues: [CaptureHealthIssue] = [],
                issueTransitions: [CaptureHealthIssueTransition] = []) {
        self.timestamp = timestamp
        self.status = status
        self.tracks = tracks
        self.disk = disk
        self.issues = issues
        self.issueTransitions = issueTransitions
    }
}

/// Pure state machine for the capture health ticker.  Media recorders only report
/// observations; this object owns policy decisions and stable issue IDs.  The clock is
/// injectable, while `tick(at:)` makes tests entirely deterministic and is the preferred
/// integration seam for a 500 ms timer in the app layer.
public final class CaptureHealthMonitor {
    private struct SampleBucket {
        var timestamp: TimeInterval
        var samples: Int64 = 0
        var drops: Int64 = 0
    }

    private struct State {
        var connected = true
        var failureMessage: String?
        var lastSampleAt: TimeInterval?
        var sampleCount: Int64 = 0
        var droppedSampleCount: Int64 = 0
        var bytesWritten: Int64 = 0
        var buckets: [SampleBucket] = []
        var audioLevel: Double?
        var recoveringUntil: TimeInterval?
    }

    public let policy: CaptureHealthPolicy
    public let tracks: Set<CaptureTrack>
    private var states: [CaptureTrack: State]
    private var freeBytes: Int64?
    private var activeIssueIDs: Set<String> = []
    private let nowProvider: () -> TimeInterval
    private let startedAt: TimeInterval
    private var stopped = false

    public init(tracks: some Sequence<CaptureTrack> = [CaptureTrack.screen],
                policy: CaptureHealthPolicy = .init(),
                now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.policy = policy
        self.tracks = Set(tracks)
        self.states = Dictionary(uniqueKeysWithValues: self.tracks.map { ($0, State()) })
        self.nowProvider = now
        self.startedAt = now()
    }

    public func recordSample(_ track: CaptureTrack, count: Int64 = 1,
                             bytesWritten: Int64 = 0,
                             at timestamp: TimeInterval? = nil) {
        guard tracks.contains(track), count > 0 else { return }
        guard !stopped else { return }
        let time = timestamp ?? nowProvider()
        var state = states[track] ?? State()
        state.sampleCount += count
        state.bytesWritten += max(0, bytesWritten)
        state.lastSampleAt = time
        appendSamples(count: count, drops: 0, at: time, to: &state)
        states[track] = state
    }

    /// Updates source liveness without changing throughput/drop-rate counters.
    public func recordHeartbeat(_ track: CaptureTrack, at timestamp: TimeInterval? = nil) {
        guard tracks.contains(track), !stopped else { return }
        var state = states[track] ?? State()
        state.lastSampleAt = timestamp ?? nowProvider()
        states[track] = state
    }

    public func recordDroppedSamples(_ track: CaptureTrack, count: Int64 = 1,
                                     at timestamp: TimeInterval? = nil) {
        guard tracks.contains(track), count > 0 else { return }
        guard !stopped else { return }
        let time = timestamp ?? nowProvider()
        var state = states[track] ?? State()
        state.droppedSampleCount += count
        // A drop is evidence that the source is alive; it must not hide a total stall.
        if state.lastSampleAt == nil { state.lastSampleAt = time }
        appendSamples(count: 0, drops: count, at: time, to: &state)
        states[track] = state
    }

    public func recordBytesWritten(_ bytes: Int64, for track: CaptureTrack) {
        guard tracks.contains(track), bytes > 0, !stopped else { return }
        var state = states[track] ?? State()
        state.bytesWritten += bytes
        states[track] = state
    }

    public func start(at timestamp: TimeInterval? = nil) {
        stopped = false
        for track in tracks {
            var state = states[track] ?? State()
            state.connected = true
            state.failureMessage = nil
            state.recoveringUntil = (timestamp ?? nowProvider()) + policy.tickInterval
            states[track] = state
        }
    }

    public func stop(at timestamp: TimeInterval? = nil) { stopped = true }

    public func setAudioLevel(_ level: Double?, for track: CaptureTrack) {
        guard tracks.contains(track), track == .microphone || track == .systemAudio else { return }
        var state = states[track] ?? State()
        state.audioLevel = level.map { min(max($0, 0), 1) }
        states[track] = state
    }

    public func setConnected(_ connected: Bool, for track: CaptureTrack,
                             at timestamp: TimeInterval? = nil) {
        guard tracks.contains(track) else { return }
        var state = states[track] ?? State()
        let time = timestamp ?? nowProvider()
        if connected && !state.connected { state.recoveringUntil = time + policy.tickInterval }
        state.connected = connected
        if connected { state.failureMessage = nil }
        states[track] = state
    }

    public func fail(_ track: CaptureTrack, message: String,
                     at timestamp: TimeInterval? = nil) {
        guard tracks.contains(track) else { return }
        var state = states[track] ?? State()
        state.connected = true
        state.failureMessage = message
        state.recoveringUntil = nil
        states[track] = state
    }

    public func recover(_ track: CaptureTrack, at timestamp: TimeInterval? = nil) {
        guard tracks.contains(track) else { return }
        var state = states[track] ?? State()
        let time = timestamp ?? nowProvider()
        state.failureMessage = nil
        state.connected = true
        state.recoveringUntil = time + policy.tickInterval
        states[track] = state
    }

    public func updateFreeBytes(_ bytes: Int64?) { freeBytes = bytes }

    public func tick() -> CaptureHealthSnapshot { tick(at: nowProvider()) }

    public func tick(at timestamp: TimeInterval) -> CaptureHealthSnapshot {
        let disk = makeDiskEstimate()
        var issues = [CaptureHealthIssue]()
        var snapshots = [TrackHealthSnapshot]()
        for track in tracks.sorted(by: { $0.rawValue < $1.rawValue }) {
            let state = states[track] ?? State()
            let window = rollingCounts(for: state, at: timestamp)
            let total = window.samples + window.drops
            let dropRate = total > 0 ? Double(window.drops) / Double(total) : 0
            let age = state.lastSampleAt.map { max(0, timestamp - $0) } ?? max(0, timestamp - startedAt)
            let staleThreshold = state.lastSampleAt == nil ? policy.startupGrace : policy.staleAfter
            let stale = age >= staleThreshold
            let status: CaptureHealthStatus
            if stopped {
                status = .stopped
            } else if state.failureMessage != nil {
                status = .failed
            } else if !state.connected {
                status = .disconnected
            } else if state.recoveringUntil.map({ timestamp < $0 }) == true {
                // Recovery is deliberately a short-lived state, not a sample. If the
                // source does not deliver a fresh sample by the next tick, stale wins.
                status = .recovering
            } else if stale {
                status = .stale
            } else if state.lastSampleAt == nil {
                status = .starting
            } else if dropRate >= policy.criticalDroppedRate {
                status = .critical
            } else if dropRate >= policy.degradedDroppedRate {
                status = .degraded
            } else {
                status = .healthy
            }
            snapshots.append(TrackHealthSnapshot(track: track, status: status,
                                                 connected: state.connected,
                                                 failureMessage: state.failureMessage,
                                                 lastSampleAt: state.lastSampleAt,
                                                 sampleCount: state.sampleCount,
                                                 droppedSampleCount: state.droppedSampleCount,
                                                 droppedSampleRate: dropRate,
                                                 audioLevel: state.audioLevel,
                                                 bytesWritten: state.bytesWritten))
            if stopped {
                // A stopped monitor is terminal and informational. Do not emit stale or
                // disconnected incidents while the recorder UI is being torn down.
            } else if state.failureMessage != nil {
                issues.append(.init(id: "track.\(track.rawValue).failed", severity: .critical,
                                    track: track, localizationKey: "capture.track.failed",
                                    context: .init(detail: state.failureMessage),
                                    diagnosticDetail: state.failureMessage))
            } else if !state.connected {
                issues.append(.init(id: "track.\(track.rawValue).disconnected", severity: .critical,
                                    track: track, localizationKey: "capture.track.disconnected"))
            } else if stale {
                issues.append(.init(id: "track.\(track.rawValue).stale", severity: .critical,
                                    track: track, localizationKey: "capture.track.stale",
                                    context: .init(seconds: age)))
            }
            if dropRate >= policy.criticalDroppedRate {
                issues.append(.init(id: "track.\(track.rawValue).drops.critical", severity: .critical,
                                    track: track, localizationKey: "capture.track.drops.critical",
                                    context: .init(rate: dropRate)))
            } else if dropRate >= policy.degradedDroppedRate {
                issues.append(.init(id: "track.\(track.rawValue).drops.degraded", severity: .warning,
                                    track: track, localizationKey: "capture.track.drops.degraded",
                                    context: .init(rate: dropRate)))
            }
        }
        if disk.status == .critical {
            issues.append(.init(id: "disk.critical", severity: .critical,
                                localizationKey: "capture.disk.critical",
                                context: .init(bytes: disk.remainingBytes)))
        } else if disk.status == .warning {
            issues.append(.init(id: "disk.warning", severity: .warning,
                                localizationKey: "capture.disk.warning",
                                context: .init(bytes: disk.remainingBytes)))
        }

        let currentIDs = Set(issues.map(\.id))
        var transitions = issues.filter { !activeIssueIDs.contains($0.id) }
            .map { CaptureHealthIssueTransition(kind: .started, issue: $0, timestamp: timestamp) }
        for resolvedID in activeIssueIDs.subtracting(currentIDs) {
            let resolved = CaptureHealthIssue(id: resolvedID, severity: .warning,
                                              localizationKey: "capture.issue.resolved")
            transitions.append(.init(kind: .resolved, issue: resolved, timestamp: timestamp))
        }
        activeIssueIDs = currentIDs
        let aggregate = aggregateStatus(trackStatuses: snapshots.map(\.status), disk: disk)
        return CaptureHealthSnapshot(timestamp: timestamp, status: aggregate,
                                     tracks: snapshots, disk: disk, issues: issues,
                                     issueTransitions: transitions)
    }

    private func makeDiskEstimate() -> CaptureDiskEstimate {
        guard let freeBytes else { return .init() }
        let rate = policy.estimatedBytesPerSecond(for: tracks)
        guard rate > 0 else { return .init(status: .healthy, freeBytes: freeBytes,
                                            estimatedBytesPerSecond: rate,
                                            estimatedSecondsRemaining: nil) }
        let usable = max(0, freeBytes - policy.diskReserveBytes)
        let seconds = Double(usable) / rate
        let bitrateCriticalBytes = Int64(rate * policy.diskCriticalMinimumSeconds)
        let criticalFreeBytes = min(policy.diskCriticalFreeBytesCap, bitrateCriticalBytes)
        let status: CaptureDiskStatus = freeBytes <= criticalFreeBytes || seconds <= policy.diskCriticalSeconds ? .critical :
            (seconds <= policy.diskWarningSeconds ? .warning : .healthy)
        return .init(status: status, freeBytes: freeBytes, estimatedBytesPerSecond: rate,
                     estimatedSecondsRemaining: seconds, expectedBytesPerSecond: rate,
                     remainingBytes: usable)
    }

    private func aggregateStatus(trackStatuses: [CaptureHealthStatus],
                                  disk: CaptureDiskEstimate) -> CaptureHealthStatus {
        if stopped { return .stopped }
        if trackStatuses.contains(.failed) { return .failed }
        if disk.status == .critical { return .critical }
        if trackStatuses.contains(.critical) || trackStatuses.contains(.stale) { return .critical }
        if trackStatuses.contains(.disconnected) { return .disconnected }
        if trackStatuses.contains(.degraded) || disk.status == .warning { return .degraded }
        if trackStatuses.contains(.recovering) { return .recovering }
        if trackStatuses.contains(.starting) { return .starting }
        return .healthy
    }

    private func appendSamples(count: Int64, drops: Int64, at timestamp: TimeInterval,
                               to state: inout State) {
        prune(&state.buckets, before: timestamp - policy.droppedRateWindow)
        if let index = state.buckets.lastIndex(where: { abs($0.timestamp - timestamp) < 0.001 }) {
            state.buckets[index].samples += count
            state.buckets[index].drops += drops
        } else {
            state.buckets.append(SampleBucket(timestamp: timestamp, samples: count, drops: drops))
        }
    }

    private func rollingCounts(for state: State, at timestamp: TimeInterval) -> (samples: Int64, drops: Int64) {
        let cutoff = timestamp - policy.droppedRateWindow
        return state.buckets.reduce(into: (samples: Int64(0), drops: Int64(0))) { result, bucket in
            guard bucket.timestamp >= cutoff, bucket.timestamp <= timestamp else { return }
            result.samples += bucket.samples
            result.drops += bucket.drops
        }
    }

    private func prune(_ buckets: inout [SampleBucket], before cutoff: TimeInterval) {
        buckets.removeAll { $0.timestamp < cutoff }
    }
}
