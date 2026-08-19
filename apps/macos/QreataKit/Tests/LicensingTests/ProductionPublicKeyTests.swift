import CryptoKit
import XCTest
@testable import Licensing

final class ProductionPublicKeyTests: XCTestCase {
    func testEmbeddedPublicKeyBase64ParsesToValidPublicKey() {
        let publicKey = ProductionLicense.publicKey

        XCTAssertEqual(publicKey.rawRepresentation.base64EncodedString(), ProductionLicense.publicKeyBase64)
    }
}
