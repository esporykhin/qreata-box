import XCTest
@testable import RenderEngine
import EditModel

final class AudioMixPlanTests: XCTestCase {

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

    func test_emptyPlan_noSegments_producesNoInsertions() {
        let state = editState(segments: [])
        let manifest = ProjectManifest.standard(
            duration: 0, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: true, hasCursor: false, now: "now")
        let plan = RenderPlan(state: state, manifest: manifest)

        let insertions = AudioMixPlanner.insertions(plan: plan)

        XCTAssertEqual(insertions, [])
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
