import CoreGraphics
import XCTest
@testable import QreataApp

final class RecordingThumbnailsTests: XCTestCase {
    func testCacheURLIsInsidePackage() {
        let url = URL(fileURLWithPath: "/tmp/a.qreataproj")
        XCTAssertEqual(RecordingThumbnails.cacheURL(for: url).lastPathComponent, "thumbnail.jpg")
        XCTAssertEqual(RecordingThumbnails.cacheURL(for: url).deletingLastPathComponent().path, url.path)
    }

    func testCachedImageRoundTrip() throws {
        let dir = try makeTempDirectory()
        let pkg = dir.appendingPathComponent("a.qreataproj")
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        XCTAssertNil(RecordingThumbnails.cachedImage(for: pkg))
        try RecordingThumbnails.writeCache(makeSolidImage(width: 64, height: 40), for: pkg)
        let image = RecordingThumbnails.cachedImage(for: pkg)
        XCTAssertEqual(image?.width, 64)
    }

    func testGenerateReturnsNilForMissingMedia() async throws {
        let dir = try makeTempDirectory()
        let pkg = dir.appendingPathComponent("a.qreataproj")
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        let image = await RecordingThumbnails.generate(for: pkg)
        XCTAssertNil(image)
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-thumbnails-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A small solid-color `CGImage`, drawn via `CGContext`, used to exercise the JPEG
    /// cache round-trip without depending on any real video asset.
    private func makeSolidImage(width: Int, height: Int) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: colorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
}
