import XCTest
@testable import RenderEngine
import EditModel

final class ExporterProgressTests: XCTestCase {

    // MARK: - ProgressMap

    func test_stage_mapsZeroToLowerBound() {
        XCTAssertEqual(ProgressMap.stage(0, into: 0...0.7), 0, accuracy: 1e-9)
        XCTAssertEqual(ProgressMap.stage(0, into: 0.7...0.85), 0.7, accuracy: 1e-9)
    }

    func test_stage_mapsOneToUpperBound() {
        XCTAssertEqual(ProgressMap.stage(1, into: 0...0.7), 0.7, accuracy: 1e-9)
        XCTAssertEqual(ProgressMap.stage(1, into: 0.85...1.0), 1.0, accuracy: 1e-9)
    }

    func test_stage_mapsHalfToMidpoint() {
        XCTAssertEqual(ProgressMap.stage(0.5, into: 0...0.7), 0.35, accuracy: 1e-9)
        XCTAssertEqual(ProgressMap.stage(0.5, into: 0.7...0.85), 0.775, accuracy: 1e-9)
        XCTAssertEqual(ProgressMap.stage(0.5, into: 0.85...1.0), 0.925, accuracy: 1e-9)
    }

    func test_stage_clampsBelowZero() {
        XCTAssertEqual(ProgressMap.stage(-0.5, into: 0.7...0.85), 0.7, accuracy: 1e-9)
    }

    func test_stage_clampsAboveOne() {
        XCTAssertEqual(ProgressMap.stage(1.5, into: 0.7...0.85), 0.85, accuracy: 1e-9)
    }

    // MARK: - ExportStages

    func test_plan_withAudioInsertions_runsAllThreeStages() {
        let plan = ExportStages.plan(hasAudioInsertions: true)

        XCTAssertEqual(plan.videoRange, 0...0.7)
        XCTAssertEqual(plan.audioRange, 0.7...0.85)
        XCTAssertEqual(plan.muxRange, 0.85...1.0)
        XCTAssertTrue(plan.hasAudio)
    }

    func test_plan_withoutAudioInsertions_skipsAudioAndMux() {
        let plan = ExportStages.plan(hasAudioInsertions: false)

        XCTAssertEqual(plan.videoRange, 0...0.7)
        XCTAssertNil(plan.audioRange)
        XCTAssertNil(plan.muxRange)
        XCTAssertFalse(plan.hasAudio)
    }

    // MARK: - Real-world derivation: no camera, no mic still yields audio if screen has content

    func test_plan_derivedFromRenderPlanWithNoCameraNoMic_hasScreenAudio() {
        let segments = [EditSegment(id: "s1", start: 0, end: 2)]
        let state = EditState(version: 1, segments: segments, zoomRegions: [],
                               background: BackgroundState(type: .solid, color: "#000000"),
                               videoPadding: 0, videoBorderRadius: 0, cameraLayer: nil,
                               updatedAt: "now")
        let manifest = ProjectManifest.standard(duration: 2, width: 1920, height: 1080, fps: 30,
                                                 hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        let renderPlan = RenderPlan(state: state, manifest: manifest)
        let insertions = AudioMixPlanner.insertions(plan: renderPlan)

        let plan = ExportStages.plan(hasAudioInsertions: !insertions.isEmpty)

        XCTAssertTrue(plan.hasAudio)
    }

    func test_plan_derivedFromRenderPlanWithZeroDuration_hasNoAudio() {
        let segments: [EditSegment] = []
        let state = EditState(version: 1, segments: segments, zoomRegions: [],
                               background: BackgroundState(type: .solid, color: "#000000"),
                               videoPadding: 0, videoBorderRadius: 0, cameraLayer: nil,
                               updatedAt: "now")
        let manifest = ProjectManifest.standard(duration: 0, width: 1920, height: 1080, fps: 30,
                                                 hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        let renderPlan = RenderPlan(state: state, manifest: manifest)
        let insertions = AudioMixPlanner.insertions(plan: renderPlan)

        let plan = ExportStages.plan(hasAudioInsertions: !insertions.isEmpty)

        XCTAssertFalse(plan.hasAudio)
    }

    // MARK: - CoordinateFlip

    func test_ciRect_flipsTopDownRectToBottomUp() {
        // A rect anchored at the top (y:0) in a 1080-tall, top-left-origin frame should
        // land at the bottom-most CI y (H - maxY = 1080 - 200 = 880).
        let rect = CGRect(x: 100, y: 0, width: 200, height: 200)

        let flipped = CoordinateFlip.ciRect(rect, inHeight: 1080)

        XCTAssertEqual(flipped, CGRect(x: 100, y: 880, width: 200, height: 200))
    }

    func test_ciRect_symmetricPaddingRectMapsToItself() {
        // A rect centered in a symmetric-padding layout (equal gap above and below) is
        // its own mirror image under the flip.
        let rect = CGRect(x: 40, y: 40, width: 1000, height: 1000)

        let flipped = CoordinateFlip.ciRect(rect, inHeight: 1080)

        XCTAssertEqual(flipped, rect)
    }

    func test_ciPoint_flipsTopDownPointToBottomUp() {
        // A point at the very top (y: 0) of a 1080-tall, top-left-origin frame should
        // land at the highest CI y (1080), and vice versa for the bottom.
        XCTAssertEqual(CoordinateFlip.ciPoint(CGPoint(x: 100, y: 0), inHeight: 1080),
                       CGPoint(x: 100, y: 1080))
        XCTAssertEqual(CoordinateFlip.ciPoint(CGPoint(x: 100, y: 1080), inHeight: 1080),
                       CGPoint(x: 100, y: 0))
    }

    func test_ciPoint_isSelfInverseAtTheMidline() {
        // The exact vertical midpoint of the frame is its own mirror image.
        XCTAssertEqual(CoordinateFlip.ciPoint(CGPoint(x: 50, y: 540), inHeight: 1080),
                       CGPoint(x: 50, y: 540))
    }

    func test_ciPoint_roundTripsWithItself() {
        // Flipping twice (once to CI space, once back) is the identity — same involution
        // property `ciRect` relies on.
        let point = CGPoint(x: 42, y: 317)
        let flipped = CoordinateFlip.ciPoint(point, inHeight: 1080)
        XCTAssertEqual(CoordinateFlip.ciPoint(flipped, inHeight: 1080), point)
    }
}
