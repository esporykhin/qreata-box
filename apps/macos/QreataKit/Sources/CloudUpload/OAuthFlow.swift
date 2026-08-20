import Foundation

/// Configuration for a Google OAuth 2.0 installed-app (loopback) flow.
public struct OAuthConfig: Equatable {
    public var clientID: String
    /// Loopback redirect URI, e.g. "http://127.0.0.1:PORT".
    public var redirectURI: String
    /// Google requires `client_secret` in the token/refresh request bodies for
    /// "Desktop app" OAuth clients even though PKCE is used and the value isn't treated
    /// as confidential for installed apps — see docs/macos-google-drive-setup.md §3.
    /// `nil` when the user/bundle hasn't supplied one; omitted from request bodies then.
    public var clientSecret: String?

    public init(clientID: String, redirectURI: String, clientSecret: String? = nil) {
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.clientSecret = clientSecret
    }
}

/// Google OAuth 2.0 authorization-code + PKCE flow for Drive access.
public enum OAuthFlow {
    public static let scope = "https://www.googleapis.com/auth/drive.file"

    private static let authorizationEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    private static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!

    /// Builds the browser-facing authorization URL for the given config/PKCE challenge/state.
    public static func authorizationURL(config: OAuthConfig, challenge: String, state: String) -> URL {
        var components = URLComponents(string: authorizationEndpoint)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: config.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline")
        ]
        return components.url!
    }

    /// Parses a loopback redirect "GET /?code=...&state=..." request line/URL.
    /// Returns nil if the state doesn't match, an error param is present, or the code is missing.
    public static func parseRedirect(requestLine: String, expectedState: String) -> String? {
        guard let target = extractRequestTarget(from: requestLine) else { return nil }
        guard let components = URLComponents(string: target) else { return nil }
        let items = components.queryItems ?? []
        let params = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })

        if params["error"] != nil { return nil }
        guard params["state"] == expectedState else { return nil }
        return params["code"]
    }

    /// Builds the POST request that exchanges an authorization code for tokens.
    public static func tokenRequest(config: OAuthConfig, code: String, verifier: String) -> URLRequest {
        var params: [String: String] = [
            "client_id": config.clientID,
            "redirect_uri": config.redirectURI,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code"
        ]
        if let clientSecret = config.clientSecret { params["client_secret"] = clientSecret }
        return formEncodedRequest(params: params)
    }

    /// Builds the POST request that exchanges a refresh token for a new access token.
    public static func refreshRequest(config: OAuthConfig, refreshToken: String) -> URLRequest {
        var params: [String: String] = [
            "client_id": config.clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        if let clientSecret = config.clientSecret { params["client_secret"] = clientSecret }
        return formEncodedRequest(params: params)
    }

    private static func extractRequestTarget(from requestLine: String) -> String? {
        // Accept either a full HTTP request line ("GET /?code=... HTTP/1.1") or a bare URL/path.
        let parts = requestLine.split(separator: " ")
        if parts.count >= 2, parts[0] == "GET" {
            return String(parts[1])
        }
        return requestLine
    }

    private static func formEncodedRequest(params: [String: String]) -> URLRequest {
        var request = URLRequest(url: tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        let body = params
            .map { key, value -> String in
                let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(encodedKey)=\(encodedValue)"
            }
            .sorted()
            .joined(separator: "&")
        request.httpBody = Data(body.utf8)
        return request
    }
}
