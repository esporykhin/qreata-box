import XCTest
@testable import EditModel

final class BackgroundImageReferenceTests: XCTestCase {
    private let projectURL = URL(fileURLWithPath: "/tmp/test.qreataproj", isDirectory: true)

    func testRelativePathResolvesInsideProject() {
        XCTAssertEqual(
            BackgroundImageReference.resolve("assets/backgrounds/photo.png", projectURL: projectURL),
            projectURL.appendingPathComponent("assets/backgrounds/photo.png").standardizedFileURL
        )
    }

    func testTraversalOutsideProjectIsRejected() {
        XCTAssertNil(BackgroundImageReference.resolve("../secret.png", projectURL: projectURL))
    }

    func testLegacyAbsoluteURLRemainsSupported() {
        XCTAssertEqual(
            BackgroundImageReference.resolve("file:///Users/me/photo.png", projectURL: projectURL),
            URL(string: "file:///Users/me/photo.png")
        )
    }
}
