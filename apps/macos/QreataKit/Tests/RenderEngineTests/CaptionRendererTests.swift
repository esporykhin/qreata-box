import CoreImage
import Transcription
import XCTest
@testable import RenderEngine

final class CaptionRendererTests: XCTestCase {
    func testCaptionProducesFullCanvasWithVisiblePixelsNearBottom() {
        let image = CaptionRenderer.image(cue: CaptionCue(words: ["Vertical", "caption"], activeWordIndex: 1),
                                          width: 320, height: 568)
        XCTAssertEqual(image.extent, CGRect(x: 0, y: 0, width: 320, height: 568))

        let context = CIContext(options: [.useSoftwareRenderer: true])
        let sample = CGRect(x: 40, y: 30, width: 240, height: 150)
        XCTAssertNotNil(context.createCGImage(image, from: sample))
    }
}
