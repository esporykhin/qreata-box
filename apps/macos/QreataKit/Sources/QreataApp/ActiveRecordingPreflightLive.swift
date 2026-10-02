import Foundation
import Recorder

@MainActor
private final class ActivePreflightSnapshotBox {
    var latest: CaptureHealthSnapshot?
}

/// Starts the production capture stack against a disposable project and waits for durable
/// media observations from every enabled source. This tests the selected devices, the exact
/// ScreenCaptureKit target and the real AVAssetWriter paths rather than a parallel mock probe.
@MainActor
enum ActiveRecordingPreflightLive {
    static func run(configuration: RecordingConfiguration, cameraID: String?, micID: String?,
                    destination: URL? = nil, timeout: TimeInterval = 4) async -> ActivePreflightReport {
        let expected: [CaptureTrack] = configuration.mode == .cameraOnly
            ? [.camera] + (configuration.captureMic ? [.microphone] : [])
            : [.screen, .systemAudio]
                + (configuration.captureCamera ? [.camera] : [])
            + (configuration.captureMic ? [.microphone] : [])
        // Probe on the same volume as the real recording, including disk reserve checks.
        let root = (destination ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(".Qreata-Preflight-\(UUID().uuidString)", isDirectory: true)
        let project = root.appendingPathComponent("probe.qreataproj", isDirectory: true)
        let box = ActivePreflightSnapshotBox()
        let handle = SessionHandleLive(configuration: configuration,
                                       cameraID: cameraID,
                                       micID: micID,
                                       captureTarget: configuration.captureTarget,
                                       capturePrivacyPolicy: configuration.capturePrivacyPolicy)
        handle.setHealthSnapshotHandler { snapshot in box.latest = snapshot }

        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try await handle.start(projectURL: project, dimensions: Dimensions(width: 0, height: 0))
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                let report = ActivePreflightEvaluator.evaluate(expectedTracks: expected,
                                                               snapshot: box.latest)
                let requiredReady = report.items
                    .filter { $0.track != .systemAudio }
                    .allSatisfy { $0.status == .ready }
                let systemAudioObserved = report.items
                    .first(where: { $0.track == .systemAudio })?.status == .ready
                if requiredReady && (configuration.mode == .cameraOnly || systemAudioObserved) { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            let report = ActivePreflightEvaluator.evaluate(expectedTracks: expected,
                                                           snapshot: box.latest)
            await handle.cancel()
            try? FileManager.default.removeItem(at: root)
            let detail = report.items.map {
                "\($0.track.rawValue)=\($0.status)/samples:\($0.sampleCount)"
            }.joined(separator: ",")
            FileLog.log("ActivePreflight: completed \(detail)")
            return report
        } catch is CancellationError {
            await handle.cancel()
            try? FileManager.default.removeItem(at: root)
            return ActivePreflightEvaluator.evaluate(expectedTracks: expected, snapshot: box.latest,
                                                     startFailure: .startup)
        } catch {
            await handle.cancel()
            try? FileManager.default.removeItem(at: root)
            FileLog.log("ActivePreflight: failed \(String(describing: error))")
            return ActivePreflightEvaluator.evaluate(expectedTracks: expected, snapshot: box.latest,
                                                     startFailure: .init(error: error))
        }
    }
}
