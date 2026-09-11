import Foundation
import Combine
import Security

enum QreataCloudError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

protocol CloudSessionStoring {
    func load() -> String?
    func save(_ value: String) throws
    func clear()
}

struct CloudSessionStore: CloudSessionStoring {
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "cc.qreata.cloud", kSecAttrAccount as String: "session"] }
    func load() -> String? {
        var q = query; q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func save(_ value: String) throws {
        let attributes = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var q = query; q.merge(attributes) { _, new in new }
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw QreataCloudError.message("Could not save the cloud session in Keychain.") }
    }
    func clear() { SecItemDelete(query as CFDictionary) }
}

@MainActor
final class QreataCloud: ObservableObject {
    @Published private(set) var signedIn = false
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var link: URL?
    @Published private(set) var progress: Double = 0
    private let store: any CloudSessionStoring
    private var cookie: String?
    private var readyVideoID: String?
    private let session: URLSession
    static let origin = URL(string: "https://qreata.cc")!

    init(session: URLSession? = nil, store: any CloudSessionStoring = CloudSessionStore()) {
        self.store = store
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 3600
        self.session = session ?? URLSession(configuration: config, delegate: CloudUploadDelegate { _ in }, delegateQueue: nil)
        cookie = store.load(); signedIn = cookie != nil
    }
    static func validateUploadURL(_ url: URL) -> Bool {
        url.scheme == "https" && (url.host?.hasSuffix(".r2.cloudflarestorage.com") == true) && url.user == nil && url.password == nil
    }
    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: Self.origin.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue(Self.origin.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw QreataCloudError.message("Invalid server response.") }
        if http.statusCode == 401 { cookie = nil; store.clear(); signedIn = false }
        guard (200..<300).contains(http.statusCode) else {
            let error = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw QreataCloudError.message(error?["error"] as? String ?? "Cloud request failed (\(http.statusCode)).")
        }
        return (data, http)
    }
    private func json(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> [String: Any] {
        let (data, _) = try await request(path, method: method, body: body)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
    func signIn(email: String, password: String) async {
        guard !busy else { return }; busy = true; status = "Signing in…"
        defer { busy = false }
        do {
            let (_, response) = try await request("api/auth/login", method: "POST", body: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password])
            let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, entry in result[String(describing: entry.key)] = String(describing: entry.value) }
            guard let token = HTTPCookie.cookies(withResponseHeaderFields: headers, for: Self.origin).first(where: { $0.name == "qreata_session" }) else { throw QreataCloudError.message("The server did not return a session.") }
            let value = "qreata_session=\(token.value)"
            try store.save(value); cookie = value; signedIn = true; status = "Signed in."
        } catch { status = error.localizedDescription }
    }
    func signOut() async {
        guard !busy else { return }; busy = true
        // Clear local access even when the network is unavailable. Server sessions expire.
        _ = try? await request("api/auth/logout", method: "POST")
        cookie = nil; store.clear(); signedIn = false; busy = false; readyVideoID = nil; link = nil; status = "Signed out."
    }
    func uploadAndShare(_ file: URL) async {
        guard !busy else { return }; busy = true; link = nil; progress = 0
        defer { busy = false }
        var reservation: String?
        do {
            if readyVideoID == nil {
                let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, size <= 1_000_000_000, file.pathExtension.lowercased() == "mp4" else { throw QreataCloudError.message("Upload an exported MP4, up to 1 GB.") }
                status = "Checking cloud storage…"
                let entry = try await json("api/cloud/videos", method: "POST", body: ["title": String(file.lastPathComponent.prefix(160)), "size": size, "contentType": "video/mp4", "folder": ""])
                guard let id = entry["id"] as? String, let raw = entry["url"] as? String, let url = URL(string: raw), Self.validateUploadURL(url) else { throw QreataCloudError.message("Invalid upload destination.") }
                reservation = id
                var put = URLRequest(url: url); put.httpMethod = "PUT"
                put.setValue("video/mp4", forHTTPHeaderField: "Content-Type"); put.setValue(String(size), forHTTPHeaderField: "Content-Length")
                status = "Uploading video…"
                let delegate = CloudUploadDelegate { [weak self] value in Task { @MainActor in self?.progress = value } }
                let (_, response) = try await session.upload(for: put, fromFile: file, delegate: delegate)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw QreataCloudError.message("Upload failed. Please retry.") }
                try Task.checkCancellation(); status = "Finalizing video…"
                _ = try await json("api/cloud/videos/\(id)", method: "POST")
                readyVideoID = id; reservation = nil
            }
            guard let id = readyVideoID else { return }
            status = "Creating sharing link…"
            _ = try await json("api/cloud/videos/\(id)", method: "PATCH", body: ["title": String(file.lastPathComponent.prefix(160)), "folder": "", "shared": true])
            let library = try await json("api/cloud/videos")
            let videos = library["videos"] as? [[String: Any]] ?? []
            guard let token = videos.first(where: { $0["id"] as? String == id })?["share_token"] as? String, token.range(of: "^[a-f0-9]{48}$", options: .regularExpression) != nil else { throw QreataCloudError.message("Video uploaded. Open My cloud to retrieve its link.") }
            link = Self.origin.appendingPathComponent("share/\(token)"); status = "Video uploaded. Anyone with the link can watch."
        } catch {
            status = error is CancellationError ? "Upload cancelled." : error.localizedDescription
            if let reservation { _ = try? await json("api/cloud/videos/\(reservation)", method: "DELETE") }
        }
    }
}

private final class CloudUploadDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let progress: @Sendable (Double) -> Void
    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward a session cookie or a video body to a redirected destination.
        completionHandler(nil)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        progress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
