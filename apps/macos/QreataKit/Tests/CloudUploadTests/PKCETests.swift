import XCTest
@testable import CloudUpload

final class PKCETests: XCTestCase {
    func testVerifierLengthAndCharset() {
        let verifier = PKCE.generateVerifier()
        XCTAssertGreaterThanOrEqual(verifier.count, 43)
        XCTAssertLessThanOrEqual(verifier.count, 128)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        XCTAssertTrue(verifier.unicodeScalars.allSatisfy { allowed.contains($0) })
    }

    func testVerifierIsDistinctPerCall() {
        let first = PKCE.generateVerifier()
        let second = PKCE.generateVerifier()
        XCTAssertNotEqual(first, second)
    }

    func testChallengeMatchesRFC7636Vector() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        XCTAssertEqual(PKCE.challenge(for: verifier), expectedChallenge)
    }
}
