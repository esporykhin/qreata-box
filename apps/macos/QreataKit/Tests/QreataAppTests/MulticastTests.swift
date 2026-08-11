import XCTest
@testable import QreataApp

@MainActor
final class MulticastTests: XCTestCase {
    func test_broadcast_callsEverySubscriber() {
        let sut = Multicast<Int>()
        var receivedA: [Int] = []
        var receivedB: [Int] = []
        sut.subscribe("a") { receivedA.append($0) }
        sut.subscribe("b") { receivedB.append($0) }

        sut.broadcast(1)
        sut.broadcast(2)

        XCTAssertEqual(receivedA, [1, 2])
        XCTAssertEqual(receivedB, [1, 2])
    }

    func test_broadcast_withNoSubscribers_isANoOp() {
        let sut = Multicast<Int>()
        sut.broadcast(1) // must not crash
        XCTAssertEqual(sut.subscriberCount, 0)
    }

    func test_unsubscribe_stopsFutureBroadcasts() {
        let sut = Multicast<Int>()
        var received: [Int] = []
        sut.subscribe("a") { received.append($0) }

        sut.broadcast(1)
        sut.unsubscribe("a")
        sut.broadcast(2)

        XCTAssertEqual(received, [1])
    }

    func test_unsubscribe_unknownKey_isANoOp() {
        let sut = Multicast<Int>()
        sut.unsubscribe("nothing-here") // must not crash
        XCTAssertEqual(sut.subscriberCount, 0)
    }

    func test_subscribe_sameKeyTwice_replacesTheHandler() {
        let sut = Multicast<Int>()
        var receivedOld: [Int] = []
        var receivedNew: [Int] = []
        sut.subscribe("a") { receivedOld.append($0) }
        sut.subscribe("a") { receivedNew.append($0) }

        sut.broadcast(1)

        XCTAssertEqual(receivedOld, [])
        XCTAssertEqual(receivedNew, [1])
        XCTAssertEqual(sut.subscriberCount, 1)
    }

    func test_subscriberCount_reflectsSubscribeAndUnsubscribe() {
        let sut = Multicast<Int>()
        XCTAssertEqual(sut.subscriberCount, 0)
        sut.subscribe("a") { _ in }
        sut.subscribe("b") { _ in }
        XCTAssertEqual(sut.subscriberCount, 2)
        sut.unsubscribe("a")
        XCTAssertEqual(sut.subscriberCount, 1)
    }
}
