import XCTest
import MediaEffects
@testable import QreataApp

final class RecordingToolsStoreTests: XCTestCase {
    private final class Clock: @unchecked Sendable { var time = 100.0 }
    private let clock = Clock()
    private lazy var store = RecordingToolsStore(now: { [clock] in clock.time })
    private let red = RecordingToolColor.palette[0]
    private let capture = CGRect(x: 100, y: 50, width: 1000, height: 500)

    private func drag(_ tool: RecordingTool, from start: CGPoint, to end: CGPoint) {
        store.begin(tool, color: red, at: start)
        store.extend(to: end)
        store.finish()
    }

    func testColorParsesHex() {
        let color = RecordingToolColor(hex: "#F43F5E")
        XCTAssertEqual(color.red, 244.0 / 255, accuracy: 0.001)
        XCTAssertEqual(color.green, 63.0 / 255, accuracy: 0.001)
        XCTAssertEqual(color.blue, 94.0 / 255, accuracy: 0.001)
    }

    func testStrokeIsNormalizedToCaptureFrame() {
        drag(.pen, from: CGPoint(x: 100, y: 50), to: CGPoint(x: 600, y: 300))
        let snapshot = store.annotationSnapshot(in: capture)
        XCTAssertEqual(snapshot.annotations.count, 1)
        let mark = snapshot.annotations[0]
        XCTAssertEqual(mark.shape, .freehand)
        XCTAssertEqual(mark.points.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(mark.points.last, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(mark.lineWidth, 4.0 / 500, accuracy: 1e-9)
        XCTAssertEqual(mark.opacity, 1)
        XCTAssertFalse(mark.glow)
    }

    func testEveryEditMovesRevisionAndInProgressStrokeIsAlreadyVisible() {
        let initial = store.annotationRevision
        store.begin(.marker, color: red, at: CGPoint(x: 200, y: 100))
        XCTAssertGreaterThan(store.annotationRevision, initial)
        let during = store.annotationRevision
        store.extend(to: CGPoint(x: 300, y: 100))
        XCTAssertGreaterThan(store.annotationRevision, during)
        let live = store.annotationSnapshot(in: capture)
        XCTAssertEqual(live.annotations.count, 1)
        XCTAssertEqual(live.annotations[0].opacity, 0.4)
        XCTAssertEqual(live.revision, store.annotationRevision)
    }

    func testFreehandIgnoresSubPixelJitterButShapesKeepTwoPoints() {
        store.begin(.pen, color: red, at: CGPoint(x: 200, y: 100))
        store.extend(to: CGPoint(x: 200.4, y: 100.3))
        store.extend(to: CGPoint(x: 210, y: 100))
        store.extend(to: CGPoint(x: 220, y: 100))
        XCTAssertEqual(store.annotations(in: capture)[0].points.count, 3)
        store.finish()
        store.begin(.arrow, color: red, at: CGPoint(x: 200, y: 100))
        store.extend(to: CGPoint(x: 250, y: 100))
        store.extend(to: CGPoint(x: 300, y: 200))
        XCTAssertEqual(store.annotations(in: capture)[1].points.count, 2)
        XCTAssertEqual(store.annotations(in: capture)[1].shape, .arrow)
    }

    func testAccidentalClickDoesNotCreateShapeOrBlur() {
        drag(.arrow, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 202, y: 101))
        drag(.rectangle, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 203, y: 100))
        drag(.blurArea, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 300, y: 103))
        XCTAssertTrue(store.isEmpty)
        XCTAssertEqual(store.permanentCount, 0)
        // A pen click is a deliberate dot.
        store.begin(.pen, color: red, at: CGPoint(x: 200, y: 100)); store.finish()
        XCTAssertEqual(store.permanentCount, 1)
    }

    func testBlurAreaBecomesRegionOnlyAfterRelease() {
        store.begin(.blurArea, color: red, at: CGPoint(x: 600, y: 300))
        store.extend(to: CGPoint(x: 350, y: 175))
        XCTAssertEqual(store.pendingBlurArea, CGRect(x: 350, y: 175, width: 250, height: 125))
        XCTAssertTrue(store.annotationSnapshot(in: capture).blurRegions.isEmpty)
        XCTAssertTrue(store.annotationSnapshot(in: capture).annotations.isEmpty)
        store.finish()
        XCTAssertNil(store.pendingBlurArea)
        let regions = store.annotationSnapshot(in: capture).blurRegions
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(regions[0].y, 0.25, accuracy: 1e-9)
        XCTAssertEqual(regions[0].width, 0.25, accuracy: 1e-9)
        XCTAssertEqual(regions[0].height, 0.25, accuracy: 1e-9)
        XCTAssertEqual(regions[0].mode, .blur)
        XCTAssertEqual(store.blurAreaCount, 1)
    }

    func testBlurAreaIsClippedToCaptureAndDroppedWhenOutside() {
        drag(.blurArea, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 600, y: 300))
        drag(.blurArea, from: CGPoint(x: 2000, y: 2000), to: CGPoint(x: 2100, y: 2100))
        let regions = store.annotationSnapshot(in: capture).blurRegions
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].x, 0)
        XCTAssertEqual(regions[0].y, 0)
        XCTAssertEqual(regions[0].width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(regions[0].height, 0.5, accuracy: 1e-9)
        XCTAssertTrue(store.annotationSnapshot(in: .zero).blurRegions.isEmpty)
        XCTAssertTrue(store.annotations(in: .zero).isEmpty)
    }

    func testLaserHoldsThenFadesThenDisappears() {
        drag(.laser, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 400, y: 100))
        XCTAssertEqual(store.permanentCount, 0)
        XCTAssertTrue(store.annotations(in: capture)[0].glow)
        XCTAssertEqual(store.annotations(in: capture)[0].opacity, 1)
        clock.time += RecordingToolsStore.laserHold + RecordingToolsStore.laserFade / 2
        let before = store.annotationRevision
        XCTAssertTrue(store.tickLasers())
        XCTAssertGreaterThan(store.annotationRevision, before)
        XCTAssertEqual(store.annotations(in: capture)[0].opacity, 0.5, accuracy: 1e-6)
        clock.time += RecordingToolsStore.laserFade
        let fading = store.annotationRevision
        XCTAssertFalse(store.tickLasers())
        XCTAssertGreaterThan(store.annotationRevision, fading)
        XCTAssertTrue(store.isEmpty)
        let settled = store.annotationRevision
        XCTAssertFalse(store.tickLasers())
        XCTAssertEqual(store.annotationRevision, settled)
    }

    func testUndoRemovesNewestPermanentItemAndSkipsLaser() {
        drag(.pen, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 300, y: 100))
        drag(.blurArea, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 300, y: 200))
        drag(.laser, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 300, y: 100))
        XCTAssertEqual(store.permanentCount, 2)
        store.undo()
        XCTAssertEqual(store.blurAreaCount, 0)
        XCTAssertEqual(store.permanentCount, 1)
        XCTAssertEqual(store.annotations(in: capture).count, 2)
        store.undo(); store.undo()
        XCTAssertEqual(store.permanentCount, 0)
        XCTAssertEqual(store.annotations(in: capture).count, 1)
    }

    func testClearRemovesEverythingIncludingStrokeInProgress() {
        drag(.rectangle, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 300, y: 200))
        store.begin(.pen, color: red, at: CGPoint(x: 200, y: 100))
        XCTAssertNotNil(store.activeBounds)
        store.clear()
        XCTAssertTrue(store.isEmpty)
        XCTAssertNil(store.activeBounds)
        store.extend(to: CGPoint(x: 1, y: 1)); store.finish()
        XCTAssertTrue(store.isEmpty)
    }

    func testClickRemovesTopmostBlurAreaUnderPointer() {
        drag(.blurArea, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 400, y: 300))
        drag(.blurArea, from: CGPoint(x: 300, y: 200), to: CGPoint(x: 500, y: 400))
        let before = store.annotationRevision
        XCTAssertFalse(store.removeBlurArea(at: CGPoint(x: 900, y: 450)))
        XCTAssertEqual(store.annotationRevision, before)
        XCTAssertTrue(store.removeBlurArea(at: CGPoint(x: 350, y: 250)))
        XCTAssertEqual(store.blurAreas, [CGRect(x: 200, y: 100, width: 200, height: 200)])
        XCTAssertGreaterThan(store.annotationRevision, before)
        store.begin(.blurArea, color: red, at: CGPoint(x: 10, y: 10))
        store.cancelActive()
        XCTAssertNil(store.pendingBlurArea)
        XCTAssertEqual(store.blurAreaCount, 1)
    }

    func testToolMetadataIsConsistent() {
        XCTAssertEqual(Set(RecordingTool.allCases.map(\.keyCode)).count, RecordingTool.allCases.count)
        XCTAssertEqual(Set(RecordingTool.allCases.map(\.shortcut)).count, RecordingTool.allCases.count)
        XCTAssertFalse(RecordingTool.drawing.contains(.blurArea))
        for tool in RecordingTool.allCases {
            XCTAssertNotEqual(QreataL10n.tr(tool.titleKey, locale: Locale(identifier: "en")), tool.titleKey)
            XCTAssertNotEqual(QreataL10n.tr(tool.titleKey, locale: Locale(identifier: "ru")), tool.titleKey)
        }
    }
}
