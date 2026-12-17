#if os(iOS)
import XCTest
@testable import AIMeter

/// The Live Activity's refresh button fetches at most every 15 s per
/// account. Only the rule is run here: a tap with a real account would
/// fetch, which reads the Keychain.
final class LiveActivityRefresherTests: XCTestCase {
    func testDueOnTheFirstTapAndAgainAfterTheFloor() {
        let now = Date()
        XCTAssertTrue(LiveActivityRefresher.isDue(last: nil, now: now))
        XCTAssertFalse(LiveActivityRefresher.isDue(last: now, now: now))
        XCTAssertFalse(LiveActivityRefresher.isDue(last: now.addingTimeInterval(-14.9), now: now))
        XCTAssertTrue(LiveActivityRefresher.isDue(last: now.addingTimeInterval(-15), now: now))
        XCTAssertEqual(LiveActivityRefresher.minimumInterval, 15)
    }

    func testTheIntentCarriesItsAccount() {
        XCTAssertEqual(RefreshLiveActivityIntent(accountID: "work").accountID, "work")
    }
}
#endif
