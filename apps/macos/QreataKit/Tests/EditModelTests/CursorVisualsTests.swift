import CoreGraphics
import XCTest
@testable import EditModel

final class CursorArrowTests: XCTestCase {
    func testPathBoundingBoxScalesWithSize() {
        let small = CursorArrow.path(size: 24).boundingBoxOfPath
        let big = CursorArrow.path(size: 48).boundingBoxOfPath

        // `size: 48` is double `size: 24` — the whole silhouette (built from a single
        // uniform scale factor, `size / baseHeight`) should double in both dimensions.
        XCTAssertEqual(big.width, small.width * 2, accuracy: 0.001)
        XCTAssertEqual(big.height, small.height * 2, accuracy: 0.001)
    }

    func testPathTipIsAtOrigin() {
        // `path(size:)`'s doc contract: the tip (hotspot) sits at `(0, 0)` regardless of
        // `size` — callers translate the whole path to position it, never re-derive the
        // hotspot from the bounding box.
        let path = CursorArrow.path(size: 24)
        XCTAssertEqual(path.boundingBoxOfPath.minX, 0, accuracy: 0.001)
        XCTAssertEqual(path.boundingBoxOfPath.minY, 0, accuracy: 0.001)
    }

    func testZeroSizeProducesADegenerateButNonCrashingPath() {
        let path = CursorArrow.path(size: 0)
        XCTAssertEqual(path.boundingBoxOfPath.width, 0, accuracy: 0.001)
        XCTAssertEqual(path.boundingBoxOfPath.height, 0, accuracy: 0.001)
    }
}

final class CursorClickHighlightTests: XCTestCase {
    func testStateAtClickInstant() throws {
        let state = try XCTUnwrap(CursorClickHighlight.state(elapsedSinceClick: 0, size: 1))
        XCTAssertEqual(state.radius, 20, accuracy: 0.001)
        XCTAssertEqual(state.alpha, 0.5, accuracy: 0.001)
    }

    func testStateAtMidpoint() throws {
        let state = try XCTUnwrap(CursorClickHighlight.state(elapsedSinceClick: 0.175, size: 1))
        XCTAssertEqual(state.radius, 28, accuracy: 0.001)
        XCTAssertEqual(state.alpha, 0.25, accuracy: 0.001)
    }

    func testStateAtFullDuration() throws {
        let state = try XCTUnwrap(CursorClickHighlight.state(elapsedSinceClick: 0.35, size: 1))
        XCTAssertEqual(state.radius, 36, accuracy: 0.001)
        XCTAssertEqual(state.alpha, 0, accuracy: 0.001)
    }

    func testStateScalesWithSize() throws {
        let state = try XCTUnwrap(CursorClickHighlight.state(elapsedSinceClick: 0, size: 2))
        XCTAssertEqual(state.radius, 40, accuracy: 0.001)
    }

    func testStateNilBeforeClick() {
        XCTAssertNil(CursorClickHighlight.state(elapsedSinceClick: -0.01, size: 1))
    }

    func testStateNilAfterDuration() {
        XCTAssertNil(CursorClickHighlight.state(elapsedSinceClick: 0.36, size: 1))
    }
}
