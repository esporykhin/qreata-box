import XCTest
@testable import QreataApp

final class LauncherWindowLayoutTests: XCTestCase {
    func test_contentSize_isLargeEnoughForControls() {
        XCTAssertGreaterThanOrEqual(LauncherWindowLayout.contentSize.width, 1_000)
        XCTAssertGreaterThanOrEqual(LauncherWindowLayout.contentSize.height, 600)
        XCTAssertEqual(LauncherWindowLayout.contentSize, CGSize(width: 1_040, height: 620))
    }

    func test_overlayMaximumSize_staysInsideLauncherBounds() {
        let overlay = LauncherWindowLayout.overlayMaximumSize(in: LauncherWindowLayout.contentSize)

        XCTAssertLessThanOrEqual(overlay.width, LauncherWindowLayout.contentSize.width - 32)
        XCTAssertLessThanOrEqual(
            overlay.height,
            LauncherWindowLayout.contentSize.height - LauncherWindowLayout.overlayVerticalInset * 2
        )
        XCTAssertEqual(overlay.width, LauncherWindowLayout.overlayMaximumWidth)
    }

    func test_deviceListHeight_isBoundedAndUsesStableRowHeight() {
        XCTAssertEqual(LauncherWindowLayout.deviceListHeight(itemCount: 3), 96)
        XCTAssertEqual(LauncherWindowLayout.deviceListHeight(itemCount: 1_000),
                       LauncherWindowLayout.deviceListMaximumHeight)
        XCTAssertEqual(LauncherWindowLayout.deviceListHeight(itemCount: -1), 0)
    }

    func test_frameKeepingTopLeft_migratesStaleSizeWithoutMovingTopEdge() {
        let saved = CGRect(x: 1087, y: 384, width: 320, height: 352)

        let migrated = LauncherWindowLayout.frameKeepingTopLeft(
            saved: saved,
            targetSize: LauncherWindowLayout.contentSize
        )

        XCTAssertEqual(migrated.size, LauncherWindowLayout.contentSize)
        XCTAssertEqual(migrated.minX, saved.minX)
        XCTAssertEqual(migrated.maxY, saved.maxY)
    }

    func test_equalItemWidth_fitsThreeControlsExactlyInsideContentWidth() {
        let width = LauncherWindowLayout.equalItemWidth(
            totalWidth: LauncherWindowLayout.contentWidth,
            itemCount: 3,
            spacing: LauncherWindowLayout.bottomControlSpacing
        )

        XCTAssertEqual(width * 3 + LauncherWindowLayout.bottomControlSpacing * 2,
                       LauncherWindowLayout.contentWidth,
                       accuracy: 0.001)
        XCTAssertEqual(LauncherWindowLayout.equalItemWidth(totalWidth: 100, itemCount: 0, spacing: 8), 0)
    }

    func test_previewSize_reactsToShapeAndSizeWithoutChangingWindow() {
        let circleSmall = LauncherWindowLayout.previewSize(shape: .circle, size: .small)
        let circleLarge = LauncherWindowLayout.previewSize(shape: .circle, size: .large)
        let rectangle = LauncherWindowLayout.previewSize(shape: .rectangle, size: .medium)

        XCTAssertEqual(circleSmall.width, circleSmall.height)
        XCTAssertGreaterThan(circleLarge.width, circleSmall.width)
        XCTAssertGreaterThan(rectangle.width, rectangle.height)
        XCTAssertEqual(LauncherWindowLayout.contentSize, CGSize(width: 1_040, height: 620))
    }
}
