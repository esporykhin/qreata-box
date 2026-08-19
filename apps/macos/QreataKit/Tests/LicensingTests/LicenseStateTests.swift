import XCTest
@testable import Licensing

final class LicenseStateTests: XCTestCase {
    private let firstLaunch = Date(timeIntervalSince1970: 1_000_000)

    func testDayZeroIsTrialWithSevenDaysLeft() {
        let state = TrialMath.state(firstLaunch: firstLaunch, lastSeen: firstLaunch, now: firstLaunch)
        XCTAssertEqual(state, .trial(daysLeft: 7))
    }

    func testDaySixPointNineIsTrialWithOneDayLeft() {
        let now = firstLaunch.addingTimeInterval(6.9 * 86400)
        let state = TrialMath.state(firstLaunch: firstLaunch, lastSeen: firstLaunch, now: now)
        XCTAssertEqual(state, .trial(daysLeft: 1))
    }

    func testDaySevenIsExpired() {
        let now = firstLaunch.addingTimeInterval(7.0 * 86400)
        let state = TrialMath.state(firstLaunch: firstLaunch, lastSeen: firstLaunch, now: now)
        XCTAssertEqual(state, .expired)
    }

    func testClockRollbackUsesLastSeenNotNow() {
        let lastSeen = firstLaunch.addingTimeInterval(5 * 86400)
        let rolledBackNow = lastSeen.addingTimeInterval(-3 * 86400)

        let state = TrialMath.state(firstLaunch: firstLaunch, lastSeen: lastSeen, now: rolledBackNow)

        // Should compute from lastSeen (day 5), not the rolled-back now (day 2).
        XCTAssertEqual(state, .trial(daysLeft: 2))
    }
}
