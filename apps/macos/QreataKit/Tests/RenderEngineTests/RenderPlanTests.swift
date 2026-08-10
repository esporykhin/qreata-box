import XCTest
@testable import RenderEngine
import EditModel

final class RenderPlanTests: XCTestCase {

    // MARK: - TrackLeadIns

    func test_leadIns_computedFromRealisticAnchors() {
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: true, hasMic: false, hasCursor: false, now: "now",
            screenStartHostTime: 87869.66,
            cameraStartHostTime: 87874.97,
            micStartHostTime: nil,
            sessionStartHostTime: 87877.855)

        let leadIns = TrackLeadIns(manifest: manifest)

        XCTAssertEqual(leadIns.screen, 8.195, accuracy: 0.0005)
        XCTAssertEqual(leadIns.camera, 2.885, accuracy: 0.0005)
        XCTAssertEqual(leadIns.mic, 0, accuracy: 0.0005)
    }

    func test_leadIns_nilAnchorsYieldZero() {
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")

        let leadIns = TrackLeadIns(manifest: manifest)

        XCTAssertEqual(leadIns.screen, 0)
        XCTAssertEqual(leadIns.camera, 0)
        XCTAssertEqual(leadIns.mic, 0)
    }

    func test_leadIns_canBeNegative() {
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now",
            screenStartHostTime: 87880,
            sessionStartHostTime: 87877.855)

        let leadIns = TrackLeadIns(manifest: manifest)

        XCTAssertEqual(leadIns.screen, -2.145, accuracy: 0.0005)
    }

    func test_plan_exposesLeadInsMatchingTrackLeadIns() {
        let segments = [EditSegment(id: "s1", start: 0, end: 1)]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: true, hasMic: false, hasCursor: false, now: "now",
            screenStartHostTime: 87869.66,
            cameraStartHostTime: 87874.97,
            micStartHostTime: nil,
            sessionStartHostTime: 87877.855)

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.leadIns, TrackLeadIns(manifest: manifest))
    }

    func test_segmentDurations_matchTrueEditedSegmentLengths() {
        let segments = [
            EditSegment(id: "s1", start: 1, end: 3),
            EditSegment(id: "s2", start: 5, end: 6.5)
        ]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 3.5, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.segmentDurations, [2, 1.5])
    }

    // MARK: - Frame schedule

    func test_frames_countAndStepForDurationAndFps() {
        // Two segments covering edited duration 2.0s, mapped with a cut.
        let segments = [
            EditSegment(id: "s1", start: 0, end: 1),
            EditSegment(id: "s2", start: 5, end: 6)
        ]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 2, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.editedDuration, 2.0, accuracy: 1e-9)
        XCTAssertEqual(plan.frames.count, 60)
        for k in 0..<60 {
            let expectedOutput = Double(k) / 30.0
            XCTAssertEqual(plan.frames[k].outputTime, expectedOutput, accuracy: 1e-9)
            let expectedSource = Timeline.sourceTime(forEdited: expectedOutput, in: segments)
            XCTAssertEqual(plan.frames[k].sourceTime, expectedSource, accuracy: 1e-9)
        }
        // Sanity: the cut is reflected — frame 29 (0.9666s, first segment) and
        // frame 30 (1.0s, second segment start) land in different segments.
        XCTAssertLessThan(plan.frames[29].sourceTime, 1.0)
        XCTAssertGreaterThanOrEqual(plan.frames[30].sourceTime, 5.0)
    }

    // MARK: - screenRanges (positive leadIn)

    func test_screenRanges_withPositiveLeadIn() {
        let segments = [
            EditSegment(id: "s1", start: 1, end: 3),
            EditSegment(id: "s2", start: 5, end: 6)
        ]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now",
            screenStartHostTime: 87869.66,
            sessionStartHostTime: 87877.855)

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.screenRanges.count, 2)
        XCTAssertEqual(plan.screenRanges[0].segmentID, "s1")
        XCTAssertEqual(plan.screenRanges[0].fileStart, 9.195, accuracy: 0.0005)
        XCTAssertEqual(plan.screenRanges[0].fileEnd, 11.195, accuracy: 0.0005)
        XCTAssertEqual(plan.screenRanges[1].segmentID, "s2")
        XCTAssertEqual(plan.screenRanges[1].fileStart, 13.195, accuracy: 0.0005)
        XCTAssertEqual(plan.screenRanges[1].fileEnd, 14.195, accuracy: 0.0005)
    }

    // MARK: - cameraRanges (negative leadIn: clamp eats start / clamp-eats-whole-range)

    func test_cameraRanges_negativeLeadInClampsStartButKeepsPositiveLength() {
        let segments = [EditSegment(id: "s1", start: 1, end: 3)]
        let state = editState(segments: segments)
        // camera leadIn = sessionStart - cameraStart = 0 - 2 = -2
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: true, hasMic: false, hasCursor: false, now: "now",
            cameraStartHostTime: 2,
            sessionStartHostTime: 0)

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.cameraRanges.count, 1)
        XCTAssertEqual(plan.cameraRanges[0].fileStart, 0, accuracy: 1e-9)
        XCTAssertEqual(plan.cameraRanges[0].fileEnd, 1, accuracy: 1e-9)
    }

    func test_cameraRanges_negativeLeadInClampEatsWholeRangeProducesEmptyValidRange() {
        let segments = [EditSegment(id: "s1", start: 0, end: 1.5)]
        let state = editState(segments: segments)
        // camera leadIn = -2
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: true, hasMic: false, hasCursor: false, now: "now",
            cameraStartHostTime: 2,
            sessionStartHostTime: 0)

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.cameraRanges.count, 1)
        XCTAssertEqual(plan.cameraRanges[0].fileStart, 0, accuracy: 1e-9)
        XCTAssertEqual(plan.cameraRanges[0].fileEnd, 0, accuracy: 1e-9)
    }

    func test_cameraRanges_emptyWhenNoCameraFile() {
        let segments = [EditSegment(id: "s1", start: 0, end: 1.5)]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertTrue(plan.cameraRanges.isEmpty)
    }

    func test_micRanges_emptyWhenNoMicFile() {
        let segments = [EditSegment(id: "s1", start: 0, end: 1.5)]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertTrue(plan.micRanges.isEmpty)
    }

    func test_micRanges_presentWhenMicFilePresent() {
        let segments = [EditSegment(id: "s1", start: 0, end: 1.5)]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: true, hasCursor: false, now: "now")

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.micRanges.count, 1)
        XCTAssertEqual(plan.micRanges[0].fileStart, 0, accuracy: 1e-9)
        XCTAssertEqual(plan.micRanges[0].fileEnd, 1.5, accuracy: 1e-9)
    }

    // MARK: - bitrate table

    func test_bitrate_table() {
        XCTAssertEqual(RenderPlan.bitrate(forHeight: 480), 4_000_000)
        XCTAssertEqual(RenderPlan.bitrate(forHeight: 720), 4_000_000)
        XCTAssertEqual(RenderPlan.bitrate(forHeight: 721), 8_000_000)
        XCTAssertEqual(RenderPlan.bitrate(forHeight: 1080), 8_000_000)
        XCTAssertEqual(RenderPlan.bitrate(forHeight: 1081), 16_000_000)
        XCTAssertEqual(RenderPlan.bitrate(forHeight: 2160), 16_000_000)
        XCTAssertEqual(RenderPlan.bitrate(forHeight: 2161), 10_000_000)
        XCTAssertEqual(RenderPlan.bitrate(forHeight: 4320), 10_000_000)
    }

    func test_videoBitrate_usesOutputHeight() {
        let segments = [EditSegment(id: "s1", start: 0, end: 1)]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 1, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.videoBitrate, 8_000_000)
    }

    // MARK: - odd dimensions rounded down to even

    func test_oddDimensions_areRoundedDownToEven() {
        let segments = [EditSegment(id: "s1", start: 0, end: 1)]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 1, width: 1921, height: 1081, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.width, 1920)
        XCTAssertEqual(plan.height, 1080)
    }

    func test_evenDimensions_areUnchanged() {
        let segments = [EditSegment(id: "s1", start: 0, end: 1)]
        let state = editState(segments: segments)
        let manifest = ProjectManifest.standard(
            duration: 1, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")

        let plan = RenderPlan(state: state, manifest: manifest)

        XCTAssertEqual(plan.width, 1920)
        XCTAssertEqual(plan.height, 1080)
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
