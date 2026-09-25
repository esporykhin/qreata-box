import SwiftUI
import XCTest
@testable import QreataApp

@MainActor
final class GradientBackgroundTests: XCTestCase {
    func testEveryAngleFillsAllFourCorners() throws {
        for size in [CGSize(width: 160, height: 100), CGSize(width: 100, height: 160)] {
            for angle in Array(stride(from: 0.0, through: 360.0, by: 15)) + [209] {
                let image = try render(angle: angle, size: size)
                for (x, y) in [(0, 0), (image.width - 1, 0), (0, image.height - 1), (image.width - 1, image.height - 1)] {
                    XCTAssertGreaterThan(alpha(image, x: x, y: y), 250, "Unfilled corner at \(angle)° in \(size)")
                }
            }
        }
    }

    func testFullTurnMatchesZeroDegrees() throws {
        let first = try render(angle: 0, size: CGSize(width: 160, height: 100))
        let fullTurn = try render(angle: 360, size: CGSize(width: 160, height: 100))
        XCTAssertEqual(first.dataProvider?.data as Data?, fullTurn.dataProvider?.data as Data?)
    }

    private func render(angle: Double, size: CGSize) throws -> CGImage {
        let renderer = ImageRenderer(content: GradientBackgroundView(from: "#667EEA", to: "#764BA2", angle: angle)
            .frame(width: size.width, height: size.height))
        renderer.scale = 1
        return try XCTUnwrap(renderer.cgImage)
    }

    private func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: -y, width: image.width, height: image.height))
        return pixel[3]
    }
}
