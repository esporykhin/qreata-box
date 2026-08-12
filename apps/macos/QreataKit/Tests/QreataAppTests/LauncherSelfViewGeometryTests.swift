import EditModel
import XCTest
@testable import QreataApp

final class LauncherSelfViewGeometryTests: XCTestCase {
    func test_resolve_rectangleMedium_matchesLegacyFixedWindowSize() {
        let geometry = LauncherSelfViewGeometry.resolve(shape: .rectangle, size: .medium)

        XCTAssertEqual(geometry.contentSize, CGSize(width: 340, height: 470))
        XCTAssertFalse(geometry.isCircularMask)
        XCTAssertEqual(geometry.cornerRadius, LauncherSelfViewGeometry.cardCornerRadius)
    }

    func test_resolve_circle_isAlwaysSquareContentWithCircularMask() {
        for size in LauncherSelfViewSize.allCases {
            let geometry = LauncherSelfViewGeometry.resolve(shape: .circle, size: size)

            XCTAssertEqual(geometry.contentSize.width, geometry.contentSize.height,
                            "circle content must be square (window is masked to a circle) for \(size)")
            XCTAssertTrue(geometry.isCircularMask)
            XCTAssertEqual(geometry.cornerRadius, geometry.contentSize.width / 2)
        }
    }

    func test_resolve_square_isSquareContentWithoutCircularMask() {
        for size in LauncherSelfViewSize.allCases {
            let geometry = LauncherSelfViewGeometry.resolve(shape: .square, size: size)

            XCTAssertEqual(geometry.contentSize.width, geometry.contentSize.height, "for \(size)")
            XCTAssertFalse(geometry.isCircularMask)
            XCTAssertEqual(geometry.cornerRadius, LauncherSelfViewGeometry.cardCornerRadius)
        }
    }

    func test_resolve_rectangle_preservesPortraitAspectRatioAcrossSizes() {
        let referenceAspect = CGFloat(340) / CGFloat(470)

        for size in LauncherSelfViewSize.allCases {
            let geometry = LauncherSelfViewGeometry.resolve(shape: .rectangle, size: size)
            let aspect = geometry.contentSize.width / geometry.contentSize.height

            XCTAssertEqual(aspect, referenceAspect, accuracy: 0.01, "for \(size)")
            XCTAssertFalse(geometry.isCircularMask)
        }
    }

    func test_resolve_largerSizesProduceLargerContent() {
        for shape in LauncherSelfViewShape.allCases {
            let small = LauncherSelfViewGeometry.resolve(shape: shape, size: .small)
            let medium = LauncherSelfViewGeometry.resolve(shape: shape, size: .medium)
            let large = LauncherSelfViewGeometry.resolve(shape: shape, size: .large)

            XCTAssertLessThan(small.contentSize.width, medium.contentSize.width, "for \(shape)")
            XCTAssertLessThan(medium.contentSize.width, large.contentSize.width, "for \(shape)")
            XCTAssertLessThan(small.contentSize.height, medium.contentSize.height, "for \(shape)")
            XCTAssertLessThan(medium.contentSize.height, large.contentSize.height, "for \(shape)")
        }
    }

    func test_cameraShapeMapping_matchesEditorsExistingThreeCases() {
        // See `LauncherSelfViewShape.cameraShape`'s doc comment: the launcher's "квадрат"
        // maps onto the editor's `.rounded` (softened-corner) look, and "прямоугольник"
        // maps onto the editor's `.square` (plain rectangle, its own "Прямоуг." label).
        XCTAssertEqual(LauncherSelfViewShape.circle.cameraShape, .circle)
        XCTAssertEqual(LauncherSelfViewShape.square.cameraShape, .rounded)
        XCTAssertEqual(LauncherSelfViewShape.rectangle.cameraShape, .square)
    }

    func test_cameraShapeMapping_isInjective() {
        let mapped = Set(LauncherSelfViewShape.allCases.map(\.cameraShape))

        XCTAssertEqual(mapped.count, LauncherSelfViewShape.allCases.count,
                        "every launcher shape must map onto a distinct CameraShape")
    }
}
