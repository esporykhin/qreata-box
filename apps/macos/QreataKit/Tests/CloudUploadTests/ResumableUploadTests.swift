import XCTest
@testable import CloudUpload

final class ResumableUploadTests: XCTestCase {
    func testInitRequestHeadersAndBody() {
        let request = ResumableUpload.initRequest(accessToken: "token-abc", fileName: "clip.mov", mimeType: "video/quicktime")

        XCTAssertEqual(request.url, URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable"))
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Upload-Content-Type"), "video/quicktime")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=UTF-8")

        let body = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        XCTAssertEqual(body["name"] as? String, "clip.mov")
    }

    func testChunkRequestContentRangeHeader() {
        let chunk = Data(repeating: 0x1, count: ResumableUpload.chunkSize)
        let sessionURL = URL(string: "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz")!
        let request = ResumableUpload.chunkRequest(sessionURL: sessionURL, chunk: chunk, offset: 0, total: 20_000_000)

        XCTAssertEqual(request.url, sessionURL)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Range"), "bytes 0-8388607/20000000")
        XCTAssertEqual(request.httpBody, chunk)
    }

    func testInterpret308WithRangeContinuesFromNextOffset() {
        // `sentUpTo` deliberately differs from the Range-derived offset (8_388_608) so a
        // regression that silently falls back to `sentUpTo` instead of parsing `Range`
        // would be caught by this assertion.
        let outcome = ResumableUpload.interpret(status: 308, headers: ["Range": "bytes=0-8388607"], body: Data(), sentUpTo: 1_234_567)
        XCTAssertEqual(outcome, .continueFrom(8_388_608))
    }

    func testInterpret308WithoutRangeContinuesFromZero() {
        // No Range header on a 308 means Google has zero bytes of this chunk — resume
        // from the start, not from `sentUpTo`.
        let outcome = ResumableUpload.interpret(status: 308, headers: [:], body: Data(), sentUpTo: 4_000_000)
        XCTAssertEqual(outcome, .continueFrom(0))
    }

    func testInterpret308WithoutRangeContinuesFromZeroEvenWhenSentUpToIsZero() {
        let outcome = ResumableUpload.interpret(status: 308, headers: [:], body: Data(), sentUpTo: 0)
        XCTAssertEqual(outcome, .continueFrom(0))
    }

    func testInterpret200WithBodyIsDone() {
        let body = "{\"id\":\"abc\"}".data(using: .utf8)!
        let outcome = ResumableUpload.interpret(status: 200, headers: [:], body: body, sentUpTo: 20_000_000)
        XCTAssertEqual(outcome, .done(fileID: "abc"))
    }

    func testInterpret201WithBodyIsDone() {
        let body = "{\"id\":\"abc\"}".data(using: .utf8)!
        let outcome = ResumableUpload.interpret(status: 201, headers: [:], body: body, sentUpTo: 20_000_000)
        XCTAssertEqual(outcome, .done(fileID: "abc"))
    }

    func testInterpret401NeedsAuthRefresh() {
        let outcome = ResumableUpload.interpret(status: 401, headers: [:], body: Data(), sentUpTo: 0)
        XCTAssertEqual(outcome, .needsAuthRefresh)
    }

    func testInterpret503RetriesSameChunk() {
        let outcome = ResumableUpload.interpret(status: 503, headers: [:], body: Data(), sentUpTo: 1_000_000)
        XCTAssertEqual(outcome, .retrySameChunk)
    }

    func testInterpret403WithBodyMessageFails() {
        let body = "{\"error\":{\"message\":\"forbidden\"}}".data(using: .utf8)!
        let outcome = ResumableUpload.interpret(status: 403, headers: [:], body: body, sentUpTo: 0)
        XCTAssertEqual(outcome, .failed("forbidden"))
    }
}
