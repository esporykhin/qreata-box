import XCTest
@testable import QreataApp

final class CountdownPolicyTests: XCTestCase {
    func test_zeroSeconds_producesNoTicks() {
        XCTAssertEqual(CountdownPolicy.ticks(forSeconds: 0), [])
    }

    func test_threeSeconds_producesDescendingTicks() {
        XCTAssertEqual(CountdownPolicy.ticks(forSeconds: 3), [3, 2, 1])
    }

    func test_fiveSeconds_producesDescendingTicks() {
        XCTAssertEqual(CountdownPolicy.ticks(forSeconds: 5), [5, 4, 3, 2, 1])
    }

    func test_negativeSeconds_producesNoTicks() {
        XCTAssertEqual(CountdownPolicy.ticks(forSeconds: -1), [])
    }
}
