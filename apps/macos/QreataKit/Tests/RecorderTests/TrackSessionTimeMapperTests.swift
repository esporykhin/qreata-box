import XCTest
import EditModel
@testable import Recorder

final class TrackSessionTimeMapperTests: XCTestCase {
    func testEarlyTrackKeepsPrerollAndSessionZeroMapsIntoChunk() {
        let mapped = TrackSessionTimeMapper.sessionTimes(localStart: 0, localEnd: 5,
                                                         trackStartHostTime: 98,
                                                         sessionStartHostTime: 100)
        XCTAssertEqual(mapped.start, -2)
        XCTAssertEqual(mapped.end, 3)
        // At session t=0, the chunk's local playhead is exactly two seconds.
        XCTAssertEqual(0 - mapped.start, 2)
        let resolver = TrackTimeResolver(chunks: [MediaChunkDescriptor(relativePath: "camera.mp4", sequence: 0,
                                                                         sessionStart: mapped.start, sessionEnd: mapped.end,
                                                                         mediaDuration: 5, state: .sealed)])
        XCTAssertEqual(resolver.localTime(forSessionTime: 0)?.localTime, 2)
    }

    func testLateTrackProducesLeadingSessionGap() {
        let mapped = TrackSessionTimeMapper.sessionTimes(localStart: 0, localEnd: 5,
                                                         trackStartHostTime: 101,
                                                         sessionStartHostTime: 100)
        XCTAssertEqual(mapped.start, 1)
        XCTAssertEqual(mapped.end, 6)
        let resolver = TrackTimeResolver(chunks: [MediaChunkDescriptor(relativePath: "mic.m4a", sequence: 0,
                                                                         sessionStart: mapped.start, sessionEnd: mapped.end,
                                                                         mediaDuration: 5, state: .sealed)])
        XCTAssertEqual(resolver.slices(in: 0..<2), [
            .gap(sessionStart: 0, sessionEnd: 1),
            .media(MediaChunkReadRange(chunk: MediaChunkDescriptor(relativePath: "mic.m4a", sequence: 0,
                                                                     sessionStart: 1, sessionEnd: 6,
                                                                     mediaDuration: 5, state: .sealed),
                                       sessionStart: 1, sessionEnd: 2, localStart: 0, localEnd: 1))
        ])
    }
}
