import AVFoundation
import XCTest
import EditModel
import Recorder
import RenderEngine
@testable import QreataApp

@MainActor
final class PlayerCutTransitionTests: XCTestCase {
    /// Opt-in regression against a disposable copy of the actual chunked recording.
    func testPlaybackAdvancesAcrossRealCutsAtNormalAndFastSpeed() async throws {
        guard let path = ProcessInfo.processInfo.environment["QREATA_PLAYBACK_QA_PROJECT"] else {
            throw XCTSkip("Set a disposable playback QA project to run native playback")
        }
        let project = URL(fileURLWithPath: path)
        let vm = try EditorViewModel(projectURL: project, store: ProjectStore())
        let screen = try await ScreenPlaybackAssetBuilder.build(projectURL: project, manifest: vm.manifest)
        let camera = try await MediaAssetBuilderLive.build(projectURL: project, manifest: vm.manifest,
                                                          role: .camera, legacyFile: vm.manifest.cameraFile)
        let player = PlayerController(viewModel: vm, screenURL: project.appendingPathComponent(vm.manifest.screenFile),
            screenAsset: screen.asset, screenLeadInOverride: screen.leadIn,
            cameraURL: nil, cameraAsset: camera, screenStartHostTime: nil, cameraStartHostTime: nil)
        player.screenPlayer.isMuted = true
        defer { player.shutdown() }
        for speed in [1.0, 4.0] {
            for (index, segment) in vm.state.segments.enumerated() {
                vm.setSegmentSpeed(id: segment.id, speed: index.isMultiple(of: 2) ? 1 : speed)
            }
            let segments = vm.state.segments
            for index in 1..<segments.count where segments[index].start - segments[index - 1].end > 0.1 {
                player.pause()
                let boundary = Timeline.editedDuration(Array(segments.prefix(index)))
                player.seek(toEdited: boundary - 0.15)
                try await Task.sleep(for: .milliseconds(250))
                player.play()
                let deadline = Date().addingTimeInterval(4)
                while Date() < deadline, vm.playheadEdited < boundary + 0.25 {
                    try await Task.sleep(for: .milliseconds(50))
                }
                XCTAssertGreaterThan(vm.playheadEdited, boundary + 0.2,
                                     "Playback stuck at cut \(index), speed \(speed)")
                XCTAssertGreaterThan(player.screenPlayer.currentTime().seconds - screen.leadIn,
                                     segments[index].start, "Playback returned to the previous segment")
                XCTAssertEqual(player.screenPlayer.rate, Float(segments[index].speed))
                XCTAssertTrue(player.isPlaying)
                player.pause()
            }
        }
    }
}
