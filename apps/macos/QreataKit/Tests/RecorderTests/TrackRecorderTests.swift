import XCTest
@testable import Recorder

final class TrackRecorderTests: XCTestCase {
    func testRecordingErrorEquatable() {
        XCTAssertEqual(RecordingError.permissionDenied("screen"),
                       RecordingError.permissionDenied("screen"))
        XCTAssertNotEqual(RecordingError.permissionDenied("screen"),
                          RecordingError.deviceUnavailable("screen"))
    }

    func testRecordedTrackResult() {
        XCTAssertEqual(RecordedTrackResult(file: "screen.mp4"),
                       RecordedTrackResult(file: "screen.mp4"))
    }
}
