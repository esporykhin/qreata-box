import Foundation

/// Google OAuth token endpoint response payload.
public struct TokenResponse: Codable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresIn: Int

    public init(accessToken: String, refreshToken: String?, expiresIn: Int) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
    }

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }

    /// Parses a token endpoint JSON body; nil on decode failure.
    public static func parse(_ data: Data) -> TokenResponse? {
        try? JSONDecoder().decode(TokenResponse.self, from: data)
    }
}
