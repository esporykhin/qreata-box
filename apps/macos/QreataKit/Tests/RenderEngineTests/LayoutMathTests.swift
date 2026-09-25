import XCTest
@testable import RenderEngine
import EditModel

final class LayoutMathTests: XCTestCase {

    // MARK: - Identity

    func test_identity_noEffects_fullFrameVideoRectNoOffsetNoRadius() {
        let state = editState()

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1920, outputHeight: 1080)

        XCTAssertEqual(layout.videoRect, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(layout.cornerRadius, 0)
        XCTAssertEqual(layout.zoomScale, 1)
        XCTAssertEqual(layout.zoomOffset, .zero)
        XCTAssertNil(layout.bubbleRect)
        XCTAssertNil(layout.bubbleShape)
    }

    // MARK: - Padding

    func test_padding100_on1920x1080_insets270PerSide() {
        let state = editState(videoPadding: 100)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1920, outputHeight: 1080)

        // minDim = 1080; inset = 100/100 * 1080 * 0.25 = 270
        XCTAssertEqual(layout.videoRect, CGRect(x: 480, y: 270, width: 960, height: 540))
    }

    func test_padding0_noInset() {
        let state = editState(videoPadding: 0)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1920, outputHeight: 1080)

        XCTAssertEqual(layout.videoRect, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    // MARK: - Corner radius

    func test_borderRadius24_isFourPercentOfInsetShortSide() {
        let state = editState(videoBorderRadius: 24)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state,
                                             outputWidth: 1920, outputHeight: 1080)

        XCTAssertEqual(layout.cornerRadius, 43.2, accuracy: 0.0001)
    }

    func test_borderRadius48_isVisibleButNeverApproachesCapsuleGeometry() {
        let state = editState(videoBorderRadius: 48)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1000, outputHeight: 1000)

        XCTAssertEqual(layout.cornerRadius, 80, accuracy: 0.0001)
        XCTAssertLessThan(layout.cornerRadius, layout.videoRect.height / 4)
    }

    func test_borderRadius48_usesInsetVideoRectRatherThanOuterCanvas() {
        let state = editState(videoPadding: 100, videoBorderRadius: 48)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state,
                                             outputWidth: 1920, outputHeight: 1080)

        XCTAssertEqual(layout.videoRect, CGRect(x: 480, y: 270, width: 960, height: 540))
        XCTAssertEqual(layout.cornerRadius, 43.2, accuracy: 0.0001)
    }

    func test_borderRadiusIsClampedToSemanticRange() {
        let oversized = LayoutMath.frameLayout(atSource: 0,
            state: editState(videoBorderRadius: 9_999), outputWidth: 1600, outputHeight: 900)
        let negative = LayoutMath.frameLayout(atSource: 0,
            state: editState(videoBorderRadius: -10), outputWidth: 1600, outputHeight: 900)

        XCTAssertEqual(oversized.cornerRadius, 72, accuracy: 0.0001)
        XCTAssertEqual(negative.cornerRadius, 0, accuracy: 0.0001)
    }

    // MARK: - Zoom

    func test_zoom2_focus100_50_offsetXClampedToNegativeHalfWidth() {
        let region = ZoomRegion(id: "z1", startTime: 0, endTime: 2, zoom: 2, x: 100, y: 50, easeIn: 0, easeOut: 0)
        let state = editState(zoomRegions: [region])

        let layout = LayoutMath.frameLayout(atSource: 1, state: state, outputWidth: 1920, outputHeight: 1080)

        XCTAssertEqual(layout.zoomScale, 2, accuracy: 0.0001)
        // videoRect.width == 1920 (no padding); offset clamps exactly to -width/2
        XCTAssertEqual(layout.zoomOffset.x, -layout.videoRect.width / 2, accuracy: 0.0001)
    }

    func test_zoom_identityOutsideRegion_scaleOneOffsetZero() {
        let region = ZoomRegion(id: "z1", startTime: 5, endTime: 6, zoom: 2, x: 0, y: 0, easeIn: 0, easeOut: 0)
        let state = editState(zoomRegions: [region])

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1920, outputHeight: 1080)

        XCTAssertEqual(layout.zoomScale, 1)
        XCTAssertEqual(layout.zoomOffset, .zero)
    }

    // MARK: - Bubble

    func test_bubble_clampedInsideFrameAtEdges() {
        let layer = CameraLayer(enabled: true, shape: .circle, x: 100, y: 0, size: 20, hiddenRanges: [])
        let state = editState(cameraLayer: layer)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1000, outputHeight: 1000)

        // size = 20/100 * 1000 = 200 -> half = 100
        // rawCenterX = 100% * 1000 = 1000, clamped to [100, 900] -> 900
        // rawCenterY = 0% * 1000 = 0, clamped to [100, 900] -> 100
        XCTAssertEqual(layout.bubbleRect, CGRect(x: 800, y: 0, width: 200, height: 200))
        XCTAssertEqual(layout.bubbleShape, .circle)
    }

    func test_bubble_centeredWhenWellInsideFrame() {
        let layer = CameraLayer(enabled: true, shape: .rounded, x: 50, y: 50, size: 20, hiddenRanges: [])
        let state = editState(cameraLayer: layer)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1000, outputHeight: 1000)

        XCTAssertEqual(layout.bubbleRect, CGRect(x: 400, y: 400, width: 200, height: 200))
        XCTAssertEqual(layout.bubbleShape, .rounded)
    }

    func test_bubble_hiddenRangeAtT_bubbleRectNil() {
        let layer = CameraLayer(enabled: true, shape: .circle, x: 50, y: 50, size: 20,
                                 hiddenRanges: [TimeRange(start: 0, end: 2)])
        let state = editState(cameraLayer: layer)

        let layout = LayoutMath.frameLayout(atSource: 1, state: state, outputWidth: 1000, outputHeight: 1000)

        XCTAssertNil(layout.bubbleRect)
        XCTAssertNil(layout.bubbleShape)
    }

    func test_bubble_outsideHiddenRange_visible() {
        let layer = CameraLayer(enabled: true, shape: .circle, x: 50, y: 50, size: 20,
                                 hiddenRanges: [TimeRange(start: 0, end: 2)])
        let state = editState(cameraLayer: layer)

        let layout = LayoutMath.frameLayout(atSource: 3, state: state, outputWidth: 1000, outputHeight: 1000)

        XCTAssertNotNil(layout.bubbleRect)
    }

    func test_cameraLayer_nil_bubbleRectNil() {
        let state = editState(cameraLayer: nil)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1920, outputHeight: 1080)

        XCTAssertNil(layout.bubbleRect)
        XCTAssertNil(layout.bubbleShape)
    }

    func test_cameraLayer_disabled_bubbleRectNil() {
        let layer = CameraLayer(enabled: false, shape: .circle, x: 50, y: 50, size: 20, hiddenRanges: [])
        let state = editState(cameraLayer: layer)

        let layout = LayoutMath.frameLayout(atSource: 0, state: state, outputWidth: 1920, outputHeight: 1080)

        XCTAssertNil(layout.bubbleRect)
        XCTAssertNil(layout.bubbleShape)
    }

    func test_columnsPreserveScreenAspectAndAlignCameraWithoutOverlap() throws {
        for side in [CameraLayout.left, .right] {
            let camera = CameraLayer(enabled: true, shape: .circle, x: 85, y: 85,
                                     size: 20, hiddenRanges: [], layout: side)
            let layout = LayoutMath.frameLayout(atSource: 0, state: editState(videoPadding: 24, cameraLayer: camera),
                                                outputWidth: 1728, outputHeight: 1080)
            let bubble = try XCTUnwrap(layout.bubbleRect)
            XCTAssertEqual(layout.videoRect.width / layout.videoRect.height, 1.6, accuracy: 0.0001)
            XCTAssertEqual(bubble.minY, layout.videoRect.minY, accuracy: 0.0001)
            XCTAssertEqual(bubble.height, layout.videoRect.height, accuracy: 0.0001)
            XCTAssertFalse(bubble.intersects(layout.videoRect))
            XCTAssertEqual(layout.bubbleShape, .rounded)
            XCTAssertEqual(bubble.midX < layout.videoRect.midX, side == .left)
        }
    }

    func test_portraitOverlayClampsItsActualDimensions() throws {
        let camera = CameraLayer(enabled: true, shape: .rounded, x: 100, y: 100,
                                 size: 40, hiddenRanges: [], aspectRatio: 0.625)
        let layout = LayoutMath.frameLayout(atSource: 0, state: editState(cameraLayer: camera),
                                            outputWidth: 1600, outputHeight: 1000)
        let bubble = try XCTUnwrap(layout.bubbleRect)
        XCTAssertEqual(bubble.width / bubble.height, 0.625, accuracy: 0.0001)
        XCTAssertEqual(bubble.maxX, 1600)
        XCTAssertEqual(bubble.maxY, 1000)
    }

    func test_legacyCameraDefaultsToOverlayAndNewSettingsRoundTrip() throws {
        let json = #"{"enabled":true,"shape":"rounded","x":50,"y":50,"size":20,"hiddenRanges":[]}"#
        var camera = try JSONDecoder().decode(CameraLayer.self, from: Data(json.utf8))
        XCTAssertEqual(camera.layout, .overlay)
        XCTAssertEqual(camera.aspectRatio, 1)
        camera.layout = .left
        camera.aspectRatio = 0.625
        camera.columnWidth = 35
        XCTAssertEqual(try JSONDecoder().decode(CameraLayer.self, from: JSONEncoder().encode(camera)), camera)
    }

    // MARK: - helpers

    private func editState(videoPadding: Double = 0, videoBorderRadius: Double = 0,
                            zoomRegions: [ZoomRegion] = [], cameraLayer: CameraLayer? = nil) -> EditState {
        EditState(
            version: 1, segments: [EditSegment(id: "s1", start: 0, end: 10)], zoomRegions: zoomRegions,
            background: BackgroundState(type: .solid, color: "#000000"),
            videoPadding: videoPadding, videoBorderRadius: videoBorderRadius, cameraLayer: cameraLayer,
            updatedAt: "now")
    }
}
