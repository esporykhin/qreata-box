import AppKit
import Foundation

struct ActivationResponse: Decodable { let license: String; let receipt: String }
private struct ActivationRequest: Encodable { let key: String; let deviceId: String; let deviceName: String }
private struct DeactivationRequest: Encodable { let key: String; let deviceId: String }

enum LicenseActivationClientError: Error { case invalidResponse; case rejected(String) }

struct LicenseActivationClient {
    var baseURL = URL(string: "https://qreata.cc")!
    var session = URLSession.shared

    func activate(key: String, deviceID: String) async throws -> ActivationResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/licenses/activate"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(ActivationRequest(key: key, deviceId: deviceID, deviceName: Host.current().localizedName ?? "Mac"))
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LicenseActivationClientError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw LicenseActivationClientError.rejected(serverMessage(data)) }
        return try JSONDecoder().decode(ActivationResponse.self, from: data)
    }

    func deactivate(key: String, deviceID: String) async {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/licenses/deactivate"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONEncoder().encode(DeactivationRequest(key: key, deviceId: deviceID))
        _ = try? await session.data(for: request)
    }

    private func serverMessage(_ data: Data) -> String {
        (try? JSONSerialization.jsonObject(with: data) as? [String: String])?["error"] ?? "Activation failed. Try again."
    }
}
