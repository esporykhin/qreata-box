import XCTest
@testable import RenderEngine
import EditModel
import AVFoundation

final class AudioMixPlanTests: XCTestCase {

    func testSpeedAndMuteFollowSelectedFragmentIntoExportPlan() {
        let segments = [EditSegment(id: "fast", start: 0, end: 4, speed: 2, muted: true),
                        EditSegment(id: "normal", start: 5, end: 6)]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(duration: 6, width: 1920, height: 1080, fps: 30,
                                                 hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        let plan = RenderPlan(state: state, manifest: manifest)
        let insertions = AudioMixPlanner.insertions(plan: plan, segments: segments)
        XCTAssertEqual(plan.editedDuration, 3)
        XCTAssertEqual(insertions[0], AudioInsertion(track: .screenAudio, fileStart: 0,
                                                      duration: 4, at: 0, outputDuration: 2, muted: true))
        XCTAssertEqual(insertions[1].at, 2)
        XCTAssertFalse(insertions[1].muted)
    }

    // MARK: - Builder contract

    /// The builder must always expose two independently addressable composition lanes,
    /// even when the source assets are empty in a unit test. This protects the export
    /// contract from regressing to a single pre-mixed track.
    func test_builderCreatesIndependentSystemAndMicMixParameters() async throws {
        let build = try await AudioMixBuilderLive.build(
            insertions: [],
            screenAsset: AVMutableComposition(),
            micAsset: AVMutableComposition(),
            settings: AudioMixState())

        XCTAssertEqual(build.audioMix.inputParameters.count, 2)
        let ids = Set(build.audioMix.inputParameters.map(\.trackID))
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(build.composition.tracks(withMediaType: .audio).count, 2)
    }

    /// Settings are applied to the composition's two lanes independently. The exact
    /// volume-ramp values are AVFoundation plumbing; the public contract here is that
    /// both lanes remain present for mute/gain processing and do not collapse together.
    func test_builderKeepsBothLanesForIndependentMuteAndGainSettings() async throws {
        let settings = AudioMixState(systemGain: 0.25, microphoneGain: 1.75,
                                      systemMuted: true, microphoneMuted: false)
        let build = try await AudioMixBuilderLive.build(
            insertions: [],
            screenAsset: AVMutableComposition(),
            micAsset: AVMutableComposition(),
            settings: settings)

        XCTAssertEqual(build.audioMix.inputParameters.count, 2)
        XCTAssertEqual(build.composition.tracks(withMediaType: .audio).count, 2)
        XCTAssertEqual(AudioMixState.effective(settings), settings)
    }

    // MARK: - Positions stitch together

    func test_twoSegments_screenAndMic_positionsStitchTogetherBackToBack() {
        let segments = [
            EditSegment(id: "s1", start: 0, end: 1),
            EditSegment(id: "s2", start: 5, end: 6)
        ]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 6, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: true, hasCursor: false, now: "now")
        let plan = RenderPlan(state: state, manifest: manifest)

        let insertions = AudioMixPlanner.insertions(plan: plan)

        XCTAssertEqual(insertions, [
            AudioInsertion(track: .screenAudio, fileStart: 0, duration: 1, at: 0),
            AudioInsertion(track: .mic, fileStart: 0, duration: 1, at: 0),
            AudioInsertion(track: .screenAudio, fileStart: 5, duration: 1, at: 1),
            AudioInsertion(track: .mic, fileStart: 5, duration: 1, at: 1)
        ])
    }

    // MARK: - Empty ranges are skipped; falls back to mic length for positioning

    func test_screenRangeClampedEmpty_screenSkippedMicUsedForBothInsertionAndPosition() {
        let segments = [
            EditSegment(id: "s1", start: 0, end: 1),
            EditSegment(id: "s2", start: 5, end: 6)
        ]
        let state = editState(segments: segments)
        // A large negative screen lead-in clamps every screen range to empty (0,0),
        // while mic (lead-in 0) stays full length.
        let manifest = ProjectManifest.standard(
            duration: 6, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: true, hasCursor: false, now: "now",
            screenStartHostTime: 100, sessionStartHostTime: 0)
        let plan = RenderPlan(state: state, manifest: manifest)

        let insertions = AudioMixPlanner.insertions(plan: plan)

        // No screenAudio insertions at all (every screen range clamped to length 0);
        // mic insertions use the mic range's own length both as content and as the
        // fallback that advances the output position.
        XCTAssertEqual(insertions, [
            AudioInsertion(track: .mic, fileStart: 0, duration: 1, at: 0),
            AudioInsertion(track: .mic, fileStart: 5, duration: 1, at: 1)
        ])
    }

    // MARK: - No mic track present

    func test_noMicFile_onlyScreenAudioInsertionsEmitted() {
        let segments = [
            EditSegment(id: "s1", start: 0, end: 2),
            EditSegment(id: "s2", start: 10, end: 11)
        ]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 11, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        let plan = RenderPlan(state: state, manifest: manifest)

        let insertions = AudioMixPlanner.insertions(plan: plan)

        XCTAssertEqual(insertions, [
            AudioInsertion(track: .screenAudio, fileStart: 0, duration: 2, at: 0),
            AudioInsertion(track: .screenAudio, fileStart: 10, duration: 1, at: 2)
        ])
    }

    // MARK: - Head-clamp shifts the insertion, never the later segments' positions

    /// Regression for a progressive-desync bug: a negative screen lead-in that partially
    /// clamps the FIRST segment's range (eats some of its head, but the range isn't fully
    /// empty) must (a) shift that segment's own insertion forward by exactly the missing
    /// head, and (b) leave the SECOND segment's `at` at its true accumulated edited
    /// position — not the shorter, clamped length of the first segment.
    func test_headClampOnFirstSegment_shiftsItsInsertionWithoutDisplacingLaterSegments() {
        let segments = [
            EditSegment(id: "s1", start: 1, end: 3), // trueDuration 2
            EditSegment(id: "s2", start: 5, end: 7)  // trueDuration 2
        ]
        let state = editState(segments: segments)
        // screen leadIn = sessionStart - screenStart = 0 - 2 = -2.
        // s1: fileStart = max(0, 1-2) = 0, fileEnd = max(0, 3-2) = 1 -> length 1 (head-clamped
        //     by 1s: trueDuration 2 - length 1 = missing head 1).
        // s2: fileStart = max(0, 5-2) = 3, fileEnd = max(0, 7-2) = 5 -> length 2, unclamped.
        let manifest = ProjectManifest.standard(
            duration: 7, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now",
            screenStartHostTime: 2, sessionStartHostTime: 0)
        let plan = RenderPlan(state: state, manifest: manifest)

        let insertions = AudioMixPlanner.insertions(plan: plan)

        XCTAssertEqual(insertions, [
            // Missing head (1s) shifts this insertion's `at` forward from 0 to 1: the
            // surviving content genuinely starts 1s later in the output.
            AudioInsertion(track: .screenAudio, fileStart: 0, duration: 1, at: 1),
            // True accumulated edited position (0 + trueDuration(s1)=2), NOT 0 + the
            // clamped screen length (1) a length-based accumulator would have produced.
            AudioInsertion(track: .screenAudio, fileStart: 3, duration: 2, at: 2)
        ])
    }

    /// When a segment is clamped to empty on BOTH tracks it contributes no insertions at
    /// all, but the accumulator must still advance by its full true duration so the next
    /// segment lands at the correct position.
    func test_bothTracksClampedEmptyForOneSegment_contributesNoInsertionsButStillAdvancesPosition() {
        let segments = [
            EditSegment(id: "s1", start: 0, end: 1), // trueDuration 1, fully clamped away
            EditSegment(id: "s2", start: 5, end: 7)  // trueDuration 2, unclamped
        ]
        let state = editState(segments: segments)
        // Both screen and mic share leadIn = 0 - 2 = -2.
        // s1: fileStart = max(0, 0-2) = 0, fileEnd = max(0, 1-2) = 0 -> length 0 (both tracks).
        // s2: fileStart = max(0, 5-2) = 3, fileEnd = max(0, 7-2) = 5 -> length 2, unclamped.
        let manifest = ProjectManifest.standard(
            duration: 7, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: true, hasCursor: false, now: "now",
            screenStartHostTime: 2, micStartHostTime: 2, sessionStartHostTime: 0)
        let plan = RenderPlan(state: state, manifest: manifest)

        let insertions = AudioMixPlanner.insertions(plan: plan)

        XCTAssertEqual(insertions, [
            AudioInsertion(track: .screenAudio, fileStart: 3, duration: 2, at: 1),
            AudioInsertion(track: .mic, fileStart: 3, duration: 2, at: 1)
        ])
    }

    func test_emptyPlan_noSegments_producesNoInsertions() {
        let state = editState(segments: [])
        let manifest = ProjectManifest.standard(
            duration: 0, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: true, hasCursor: false, now: "now")
        let plan = RenderPlan(state: state, manifest: manifest)

        let insertions = AudioMixPlanner.insertions(plan: plan)

        XCTAssertEqual(insertions, [])
    }

    /// A modern screen chunk is video-only.  If SCK audio never produced a sealed chunk,
    /// using the legacy `screen.mp4` fallback would create a fictitious/duplicate audio
    /// lane instead of the intentional silence represented by the missing track.
    func test_modernVideoOnlyScreenWithoutSystemAudioDoesNotFallBackToLegacyScreenAudio() {
        let screen = MediaChunkDescriptor(relativePath: "screen.mp4", sequence: 0,
                                          sessionStart: 0, sessionEnd: 2, mediaDuration: 2,
                                          state: .sealed)
        var manifest = ProjectManifest.standard(duration: 2, width: 1920, height: 1080, fps: 30,
                                                hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        manifest.mediaTracks = [MediaTrackDescriptor(role: .screen, chunks: [screen])]
        let plan = RenderPlan(state: editState(segments: [EditSegment(id: "s", start: 0, end: 2)]),
                              manifest: manifest)

        XCTAssertFalse(plan.usesLegacyEmbeddedScreenAudio)
        XCTAssertEqual(AudioMixPlanner.insertions(plan: plan), [])
    }

    // MARK: - helpers

    private func editState(segments: [EditSegment]) -> EditState {
        EditState(
            version: 1, segments: segments, zoomRegions: [],
            background: BackgroundState(type: .solid, color: "#000000"),
            videoPadding: 0, videoBorderRadius: 0, cameraLayer: nil,
            updatedAt: "now")
    }
}
