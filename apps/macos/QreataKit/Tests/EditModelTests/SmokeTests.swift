import XCTest
@testable import EditModel

final class SmokeTests: XCTestCase {
    func testModuleLoads() {
        XCTAssertEqual(EditModelModule.name, "EditModel")
    }
}
