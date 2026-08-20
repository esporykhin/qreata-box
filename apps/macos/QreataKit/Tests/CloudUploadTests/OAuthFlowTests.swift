import XCTest
@testable import CloudUpload

final class OAuthFlowTests: XCTestCase {
    let config = OAuthConfig(clientID: "test-client-id", redirectURI: "http://127.0.0.1:8080")

    func testAuthorizationURLContainsExpectedParams() {
        let url = OAuthFlow.authorizationURL(config: config, challenge: "test-challenge", state: "test-state")
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        XCTAssertEqual(items["client_id"], config.clientID)
        XCTAssertEqual(items["redirect_uri"], config.redirectURI)
        XCTAssertEqual(items["scope"], OAuthFlow.scope)
        XCTAssertEqual(items["state"], "test-state")
        XCTAssertEqual(items["code_challenge"], "test-challenge")
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["response_type"], "code")
        XCTAssertEqual(items["access_type"], "offline")
    }

    func testParseRedirectExtractsCode() {
        let requestLine = "GET /?code=abc123&state=expected-state HTTP/1.1"
        let code = OAuthFlow.parseRedirect(requestLine: requestLine, expectedState: "expected-state")
        XCTAssertEqual(code, "abc123")
    }

    func testParseRedirectRejectsWrongState() {
        let requestLine = "GET /?code=abc123&state=wrong-state HTTP/1.1"
        let code = OAuthFlow.parseRedirect(requestLine: requestLine, expectedState: "expected-state")
        XCTAssertNil(code)
    }

    func testParseRedirectRejectsAccessDenied() {
        let requestLine = "GET /?error=access_denied&state=expected-state HTTP/1.1"
        let code = OAuthFlow.parseRedirect(requestLine: requestLine, expectedState: "expected-state")
        XCTAssertNil(code)
    }

    func testTokenRequestIsFormEncodedWithExpectedParams() {
        let request = OAuthFlow.tokenRequest(config: config, code: "auth-code", verifier: "verifier-value")

        XCTAssertEqual(request.url, URL(string: "https://oauth2.googleapis.com/token"))
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")

        let params = formParams(from: request)
        XCTAssertEqual(params["client_id"], config.clientID)
        XCTAssertEqual(params["redirect_uri"], config.redirectURI)
        XCTAssertEqual(params["code"], "auth-code")
        XCTAssertEqual(params["code_verifier"], "verifier-value")
        XCTAssertEqual(params["grant_type"], "authorization_code")
    }

    func testRefreshRequestIsFormEncodedWithExpectedParams() {
        let request = OAuthFlow.refreshRequest(config: config, refreshToken: "refresh-value")

        XCTAssertEqual(request.url, URL(string: "https://oauth2.googleapis.com/token"))
        XCTAssertEqual(request.httpMethod, "POST")

        let params = formParams(from: request)
        XCTAssertEqual(params["client_id"], config.clientID)
        XCTAssertEqual(params["refresh_token"], "refresh-value")
        XCTAssertEqual(params["grant_type"], "refresh_token")
    }

    // MARK: - client_secret (required by Google for Desktop-type OAuth clients)

    func testTokenRequestOmitsClientSecretWhenNotConfigured() {
        let request = OAuthFlow.tokenRequest(config: config, code: "auth-code", verifier: "verifier-value")
        XCTAssertNil(formParams(from: request)["client_secret"])
    }

    func testTokenRequestIncludesClientSecretWhenConfigured() {
        let withSecret = OAuthConfig(clientID: config.clientID, redirectURI: config.redirectURI, clientSecret: "shh-secret")
        let request = OAuthFlow.tokenRequest(config: withSecret, code: "auth-code", verifier: "verifier-value")
        XCTAssertEqual(formParams(from: request)["client_secret"], "shh-secret")
    }

    func testRefreshRequestOmitsClientSecretWhenNotConfigured() {
        let request = OAuthFlow.refreshRequest(config: config, refreshToken: "refresh-value")
        XCTAssertNil(formParams(from: request)["client_secret"])
    }

    func testRefreshRequestIncludesClientSecretWhenConfigured() {
        let withSecret = OAuthConfig(clientID: config.clientID, redirectURI: config.redirectURI, clientSecret: "shh-secret")
        let request = OAuthFlow.refreshRequest(config: withSecret, refreshToken: "refresh-value")
        XCTAssertEqual(formParams(from: request)["client_secret"], "shh-secret")
    }

    func testTokenResponseParsesSnakeCaseJSON() {
        let json = """
        {"access_token":"token-value","refresh_token":"refresh-value","expires_in":3600}
        """.data(using: .utf8)!

        let response = TokenResponse.parse(json)
        XCTAssertEqual(response, TokenResponse(accessToken: "token-value", refreshToken: "refresh-value", expiresIn: 3600))
    }

    func testTokenResponseParseReturnsNilOnInvalidJSON() {
        let json = "not json".data(using: .utf8)!
        XCTAssertNil(TokenResponse.parse(json))
    }

    private func formParams(from request: URLRequest) -> [String: String] {
        guard let body = request.httpBody, let bodyString = String(data: body, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        for pair in bodyString.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).removingPercentEncoding ?? String(parts[0])
            let value = String(parts[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(parts[1])
            result[key] = value
        }
        return result
    }
}
