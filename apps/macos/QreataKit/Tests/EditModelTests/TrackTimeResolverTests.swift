import Foundation
import XCTest
@testable import EditModel

final class TrackTimeResolverTests: XCTestCase {
    private func chunk(_ path: String, _ sequence: Int, _ start: Double, _ end: Double,
                       duration: Double? = nil, state: MediaChunkState = .sealed) -> MediaChunkDescriptor {
        MediaChunkDescriptor(relativePath: path, sequence: sequence, sessionStart: start, sessionEnd: end,
                             mediaDuration: duration ?? end - start, state: state)
    }

    func test_chunkDescriptors_roundTripAsAdditiveManifestField() throws {
        let chunks = [chunk("chunks/screen-0000.mp4", 0, 0, 4)]
        let manifest = ProjectManifest.standard(duration: 4, width: 1920, height: 1080, fps: 30,
                                                hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        var chunked = manifest
        chunked.mediaTracks = [MediaTrackDescriptor(role: .screen, chunks: chunks)]

        let decoded = try JSONDecoder().decode(ProjectManifest.self, from: JSONEncoder().encode(chunked))
        XCTAssertEqual(decoded.mediaChunks(for: .screen), chunks)
        XCTAssertNil(decoded.mediaTracks?.first(where: { $0.role == .camera }))

        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(chunked)) as? [String: Any]
        let tracks = encoded?["mediaTracks"] as? [[String: Any]]
        XCTAssertEqual(tracks?.count, 1)
        XCTAssertEqual(tracks?.first?["role"] as? String, "screen")
        XCTAssertNotNil(tracks?.first?["chunks"] as? [[String: Any]])
    }

    func test_contiguousChunks_mapAcrossBoundaryWithoutConcatenationGuesswork() {
        let first = chunk("chunks/screen-0000.mp4", 0, 0, 4)
        let second = chunk("chunks/screen-0001.mp4", 1, 4, 8)
        let resolver = TrackTimeResolver(chunks: [second, first])

        XCTAssertEqual(resolver.localTime(forSessionTime: 3.5)?.chunk, first)
        XCTAssertEqual(resolver.localTime(forSessionTime: 3.5)?.localTime, 3.5)
        XCTAssertEqual(resolver.localTime(forSessionTime: 4)?.chunk, second)
        XCTAssertEqual(resolver.localTime(forSessionTime: 4)?.localTime, 0)
        XCTAssertEqual(resolver.slices(in: 0..<8), [
            .media(MediaChunkReadRange(chunk: first, sessionStart: 0, sessionEnd: 4, localStart: 0, localEnd: 4)),
            .media(MediaChunkReadRange(chunk: second, sessionStart: 4, sessionEnd: 8, localStart: 0, localEnd: 4))
        ])
    }

    func test_gapIsAnExplicitSliceRatherThanCollapsedTimeline() {
        let first = chunk("0.mp4", 0, 0, 2)
        let second = chunk("1.mp4", 1, 4, 6)
        let resolver = TrackTimeResolver(chunks: [first, second])

        XCTAssertNil(resolver.localTime(forSessionTime: 3))
        XCTAssertEqual(resolver.slices(in: 0..<6), [
            .media(MediaChunkReadRange(chunk: first, sessionStart: 0, sessionEnd: 2, localStart: 0, localEnd: 2)),
            .gap(sessionStart: 2, sessionEnd: 4),
            .media(MediaChunkReadRange(chunk: second, sessionStart: 4, sessionEnd: 6, localStart: 0, localEnd: 2))
        ])
    }

    func test_lateTrackStartKeepsLeadingGap() {
        let camera = chunk("camera-0.mp4", 0, 2, 5)
        let resolver = TrackTimeResolver(chunks: [camera])

        XCTAssertEqual(resolver.slices(in: 0..<5), [
            .gap(sessionStart: 0, sessionEnd: 2),
            .media(MediaChunkReadRange(chunk: camera, sessionStart: 2, sessionEnd: 5, localStart: 0, localEnd: 3))
        ])
    }

    func test_cutSpanningChunksRetainsEachChunkLocalRange() {
        let first = chunk("0.mp4", 0, 0, 4)
        let second = chunk("1.mp4", 1, 4, 8)
        let resolver = TrackTimeResolver(chunks: [first, second])

        XCTAssertEqual(resolver.mediaRanges(in: 1..<5), [
            MediaChunkReadRange(chunk: first, sessionStart: 1, sessionEnd: 4, localStart: 1, localEnd: 4),
            MediaChunkReadRange(chunk: second, sessionStart: 4, sessionEnd: 5, localStart: 0, localEnd: 1)
        ])
    }

    func test_openChunkNeverBecomesPlayableAfterCrash() {
        let resolver = TrackTimeResolver(chunks: [chunk("open.mp4", 0, 0, 4, state: .open)])
        XCTAssertTrue(resolver.sealedChunks.isEmpty)
        XCTAssertEqual(resolver.slices(in: 0..<4), [.gap(sessionStart: 0, sessionEnd: 4)])
    }
}
