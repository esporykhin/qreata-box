import AVFoundation
import Foundation

/// Tiny PCM peak meter for health only. It intentionally samples at most 4 KiB per media
/// callback: enough to prove the audio stream is alive without turning recording health
/// into a DSP workload.
enum CaptureHealthAudioLevel {
    static func peak(sampleBuffer: CMSampleBuffer) -> Double? {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM,
              let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let length = min(CMBlockBufferGetDataLength(block), 4096)
        guard length > 0 else { return 0 }
        var bytes = [UInt8](repeating: 0, count: length)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length,
                                         destination: &bytes) == kCMBlockBufferNoErr else { return nil }
        let bits = Int(asbd.mBitsPerChannel)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        return peak(bytes: bytes, bitsPerSample: bits, isFloat: isFloat)
    }

    static func peak(bytes: [UInt8], bitsPerSample: Int, isFloat: Bool) -> Double? {
        let width = max(1, bitsPerSample / 8)
        guard width == 2 || width == 4 else { return nil }
        var peak = 0.0
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for offset in stride(from: 0, to: raw.count - (raw.count % width), by: width) {
                let value: Double
                if isFloat, width == 4 {
                    value = abs(Double(base.loadUnaligned(fromByteOffset: offset, as: Float.self)))
                } else if width == 2 {
                    value = abs(Double(base.loadUnaligned(fromByteOffset: offset, as: Int16.self))) / Double(Int16.max)
                } else {
                    value = abs(Double(base.loadUnaligned(fromByteOffset: offset, as: Int32.self))) / Double(Int32.max)
                }
                if value.isFinite { peak = max(peak, value) }
            }
        }
        return min(1, peak)
    }
}

/// Serializes the otherwise pure `CaptureHealthMonitor` for real media callbacks.  The
/// recorder output queues only submit observations; the app owner calls `tick` every 500ms
/// and publishes its returned snapshot on the main actor.
public final class LiveCaptureHealth: @unchecked Sendable {
    private let lock = NSLock()
    private let monitor: CaptureHealthMonitor

    public init(tracks: some Sequence<CaptureTrack>, policy: CaptureHealthPolicy = .init(),
                now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        monitor = CaptureHealthMonitor(tracks: tracks, policy: policy, now: now)
        monitor.start()
    }

    public func observe(_ event: CaptureHealthEvent) {
        lock.lock(); defer { lock.unlock() }
        switch event {
        case let .heartbeat(track): monitor.recordHeartbeat(track)
        case let .sample(track, bytes): monitor.recordSample(track, bytesWritten: bytes)
        case let .dropped(track, count): monitor.recordDroppedSamples(track, count: count)
        case let .failed(track, message): monitor.fail(track, message: message)
        case let .connected(track, connected): monitor.setConnected(connected, for: track)
        case let .audioLevel(track, level): monitor.setAudioLevel(level, for: track)
        }
    }

    public func tick(freeBytes: Int64?, at timestamp: TimeInterval? = nil) -> CaptureHealthSnapshot {
        lock.lock(); defer { lock.unlock() }
        monitor.updateFreeBytes(freeBytes)
        return timestamp.map(monitor.tick(at:)) ?? monitor.tick()
    }

    public func stop() {
        lock.lock(); defer { lock.unlock() }
        monitor.stop()
    }
}

/// A deliberately injectable disk probe so preflight and warning policy can be tested
/// without relying on the host volume.  The actual probe chooses the nearest existing
/// ancestor, because the `.qreataproj` package itself does not exist before writers start.
public enum CaptureDiskSafety {
    public static func availableImportantUsageBytes(at destination: URL) -> Int64? {
        var probe = destination
        let fm = FileManager.default
        while !fm.fileExists(atPath: probe.path), probe.path != "/" {
            probe.deleteLastPathComponent()
        }
        guard let values = try? probe.resourceValues(forKeys: [
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]) else {
            return nil
        }
        // Important-usage capacity may include purgeable APFS space that an active media
        // writer cannot reclaim quickly enough. The smaller value is the safe budget.
        let immediatelyAvailable = values.volumeAvailableCapacity.map(Int64.init)
        let importantUsage = values.volumeAvailableCapacityForImportantUsage
        return [immediatelyAvailable, importantUsage].compactMap { $0 }.min()
    }

    /// Throws before any media writer is opened. Unknown capacity is intentionally not a
    /// block: remote/odd volumes may not report it, while runtime health continues showing
    /// an unknown disk state instead of rejecting a usable recording.
    @discardableResult
    public static func preflight(destination: URL, tracks: some Sequence<CaptureTrack>,
                                 policy: CaptureHealthPolicy = .init(),
                                 availableBytes: (URL) -> Int64? = availableImportantUsageBytes) throws -> CaptureDiskEstimate {
        let trackSet = Set(tracks)
        guard let free = availableBytes(destination) else { return .init() }
        let monitor = CaptureHealthMonitor(tracks: trackSet, policy: policy, now: { 0 })
        monitor.updateFreeBytes(free)
        let estimate = monitor.tick(at: 0).disk
        // Recording duration is unknown. Starting inside the warning window merely
        // postpones a likely mid-take failure, so warning and critical both block.
        guard estimate.status == .healthy else { throw RecordingError.diskSpace(estimate) }
        return estimate
    }
}
