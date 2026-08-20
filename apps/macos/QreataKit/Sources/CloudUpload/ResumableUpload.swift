import Foundation

/// Outcome of interpreting a resumable-upload chunk response.
public enum ChunkOutcome: Equatable {
    case continueFrom(Int)
    case done(fileID: String)
    case needsAuthRefresh
    case retrySameChunk
    case failed(String)
}

/// Drive v3 resumable-upload state machine, driven over an injected `HTTPTransport`.
public struct ResumableUpload {
    public static let chunkSize = 8 * 1024 * 1024

    private static let initEndpoint = URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable")!

    /// Builds the request that opens a resumable upload session.
    public static func initRequest(accessToken: String, fileName: String, mimeType: String) -> URLRequest {
        var request = URLRequest(url: initEndpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(mimeType, forHTTPHeaderField: "X-Upload-Content-Type")
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["name": fileName])
        return request
    }

    /// Builds the PUT request for a single chunk against the session URL.
    public static func chunkRequest(sessionURL: URL, chunk: Data, offset: Int, total: Int) -> URLRequest {
        var request = URLRequest(url: sessionURL)
        request.httpMethod = "PUT"
        let lastByte = offset + chunk.count - 1
        request.setValue("bytes \(offset)-\(lastByte)/\(total)", forHTTPHeaderField: "Content-Range")
        request.httpBody = chunk
        return request
    }

    /// Interprets a chunk response into the next state-machine action.
    public static func interpret(status: Int, headers: [String: String], body: Data, sentUpTo: Int) -> ChunkOutcome {
        switch status {
        case 308:
            if let range = headerValue(headers, "Range"), let upperBound = parseRangeUpperBound(range) {
                return .continueFrom(upperBound + 1)
            }
            // No Range header on a 308 means Google received zero bytes of this chunk
            // (see resumable-upload docs) — resume from the start, not from whatever was
            // last attempted.
            return .continueFrom(0)
        case 200, 201:
            if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let fileID = json["id"] as? String {
                return .done(fileID: fileID)
            }
            return .failed("Missing file id in response")
        case 401:
            return .needsAuthRefresh
        case 500...599:
            return .retrySameChunk
        default:
            return .failed(errorMessage(from: body, status: status))
        }
    }

    private static func headerValue(_ headers: [String: String], _ name: String) -> String? {
        if let value = headers[name] { return value }
        return headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    private static func parseRangeUpperBound(_ range: String) -> Int? {
        // Expected form: "bytes=0-8388607"
        guard let dashRange = range.range(of: "-") else { return nil }
        let upper = range[dashRange.upperBound...]
        return Int(upper)
    }

    private static func errorMessage(from body: Data, status: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let error = json["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }
        return "Upload failed with status \(status)"
    }
}
