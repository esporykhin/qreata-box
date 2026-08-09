import XCTest
@testable import Recorder

final class TrackRecorderTests: XCTestCase {
    func testRecordingErrorEquatable() {
        XCTAssertEqual(RecordingError.permissionDenied("screen"),
                       RecordingError.permissionDenied("screen"))
        XCTAssertNotEqual(RecordingError.permissionDenied("screen"),
                          RecordingError.deviceUnavailable("screen"))
    }

}
