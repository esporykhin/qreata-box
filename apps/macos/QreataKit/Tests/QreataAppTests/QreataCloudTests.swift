import XCTest
@testable import QreataApp

private final class MemoryCloudSession: CloudSessionStoring {
    var value: String?
    func load() -> String? { value }
    func save(_ value: String) throws { self.value = value }
    func clear() { value = nil }
}

private final class CloudMockProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, String, [String: String]))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (code, body, headers) = Self.handler!(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class QreataCloudTests: XCTestCase {
    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CloudMockProtocol.self]
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }
    func testOnlyPrivateR2UploadDestinationsAreAccepted() {
        XCTAssertTrue(QreataCloud.validateUploadURL(URL(string: "https://abc.r2.cloudflarestorage.com/bucket/video")!))
        for raw in ["http://abc.r2.cloudflarestorage.com/video", "https://evil.example/video", "https://abc.r2.cloudflarestorage.com.evil.example/video", "https://user:secret@abc.r2.cloudflarestorage.com/video"] {
            XCTAssertFalse(QreataCloud.validateUploadURL(URL(string: raw)!))
        }
    }
    func testLoginPersistsSessionButNotPassword() async {
        CloudMockProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/auth/login")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://qreata.cc")
            return (200, "{\"ok\":true}", ["Set-Cookie": "qreata_session=test-session; Path=/; Secure; HttpOnly"])
        }
        let store = MemoryCloudSession()
        let cloud = QreataCloud(session: session(), store: store)
        await cloud.signIn(email: "person@example.invalid", password: "not-a-real-password")
        XCTAssertTrue(cloud.signedIn)
        XCTAssertEqual(store.value, "qreata_session=test-session")
        XCTAssertFalse(cloud.busy)
    }
    func testExpiredSessionClearsKeychain() async {
        CloudMockProtocol.handler = { _ in (401, "{\"error\":\"Please sign in.\"}", [:]) }
        let store = MemoryCloudSession(); store.value = "qreata_session=expired"
        let cloud = QreataCloud(session: session(), store: store)
        await cloud.signIn(email: "person@example.invalid", password: "incorrect-password")
        XCTAssertFalse(cloud.signedIn); XCTAssertNil(store.value)
        XCTAssertEqual(cloud.status, "Please sign in.")
    }
    func testUploadFinalizesBeforeSharingAndDoesNotLeakSessionToR2() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try Data("test video".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let token = String(repeating: "a", count: 48)
        var paths: [String] = []
        CloudMockProtocol.handler = { request in
            let path = request.url!.path; paths.append("\(request.httpMethod!) \(path)")
            if request.url!.host != "qreata.cc" {
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                return (200, "", [:])
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "qreata_session=test")
            switch (request.httpMethod!, path) {
            case ("POST", "/api/cloud/videos"): return (200, "{\"id\":\"video-id\",\"url\":\"https://abc.r2.cloudflarestorage.com/staging\"}", [:])
            case ("GET", "/api/cloud/videos"): return (200, "{\"videos\":[{\"id\":\"video-id\",\"share_token\":\"\(token)\"}]}", [:])
            default: return (200, "{}", [:])
            }
        }
        let store = MemoryCloudSession(); store.value = "qreata_session=test"
        let cloud = QreataCloud(session: session(), store: store)
        await cloud.uploadAndShare(file)
        XCTAssertEqual(cloud.link?.absoluteString, "https://qreata.cc/share/\(token)")
        XCTAssertEqual(paths, ["POST /api/cloud/videos", "PUT /staging", "POST /api/cloud/videos/video-id", "PATCH /api/cloud/videos/video-id", "GET /api/cloud/videos"])
    }
}
