import XCTest
import UsageKit
@testable import AIMeter

final class NotificationPreferencesTests: XCTestCase {
    private var scratch: ScratchDefaults!

    override func setUp() {
        scratch = ScratchDefaults()
    }

    override func tearDown() {
        scratch.wipe()
    }

    private func prefs(_ accountID: String) -> NotificationPreferences {
        NotificationPreferences(accountID: accountID, defaults: scratch.defaults)
    }

    func testEverySmartAlertIsOffByDefaultExceptSignIn() {
        let p = prefs("a")
        for alert in SmartAlert.allCases {
            XCTAssertEqual(p.isEnabled(alert), alert == .reauth, "\(alert)")
        }
    }

    /// A run-out warning is remembered as scheduled; a reschedule forgets
    /// the ones whose time hasn't come (they were taken back) and keeps
    /// those that went out, tapped away or not, until the account goes.
    func testARunOutWarningThatWentOutIsRemembered() {
        let p = prefs("a")
        let now = Date(timeIntervalSince1970: 1_793_000_000)
        let reset = now.addingTimeInterval(3600)
        let fired = NotificationPreferences.RunOutSchedule(resetsAt: reset, firesAt: now.addingTimeInterval(-60))
        let pending = NotificationPreferences.RunOutSchedule(resetsAt: reset.addingTimeInterval(86_400), firesAt: now.addingTimeInterval(600))
        p.setRunOutScheduled(fired, for: .session)
        p.setRunOutScheduled(pending, for: .weekly)
        XCTAssertNil(prefs("b").runOutScheduled(for: .session), "another account's")

        p.forgetRunOutsNotYetDue(now: now)
        XCTAssertEqual(p.runOutScheduled(for: .session), fired)
        XCTAssertNil(p.runOutScheduled(for: .weekly), "taken back before its time")

        XCTAssertTrue(NotificationScheduler.firedAlready(p.runOutScheduled(for: .session), resetsAt: reset.addingTimeInterval(0.4), now: now))
        XCTAssertFalse(NotificationScheduler.firedAlready(p.runOutScheduled(for: .session), resetsAt: reset.addingTimeInterval(5 * 3600), now: now), "the next window is a new one")
        XCTAssertFalse(NotificationScheduler.firedAlready(pending, resetsAt: pending.resetsAt, now: now), "not out yet")
        XCTAssertFalse(NotificationScheduler.firedAlready(nil, resetsAt: reset, now: now))

        p.clear()
        XCTAssertNil(p.runOutScheduled(for: .session), "gone with the account")
    }

    func testSmartAlertTogglesRoundTripPerAccount() {
        let a = prefs("a"), b = prefs("b")
        a.setEnabled(true, .runOut)
        XCTAssertTrue(a.isEnabled(.runOut))
        XCTAssertFalse(b.isEnabled(.runOut), "another account's toggle is independent")
        a.setEnabled(false, .reauth)
        XCTAssertFalse(a.isEnabled(.reauth))
        XCTAssertTrue(b.isEnabled(.reauth), "the on-by-default family stays on elsewhere")
    }

    func testPerWindowResetTogglesAreKeyedByKind() {
        let p = prefs("a")
        p.setEnabled(true, for: .modelSpecific("Fable"))
        XCTAssertTrue(p.isEnabled(for: .modelSpecific("Fable")))
        XCTAssertFalse(p.isEnabled(for: .session))
    }

    func testNearLimitThresholdDefaultsAndClamps() {
        let p = prefs("a")
        XCTAssertEqual(p.nearLimitThreshold, 80)
        p.nearLimitThreshold = 10
        XCTAssertEqual(p.nearLimitThreshold, 50)
        p.nearLimitThreshold = 99
        XCTAssertEqual(p.nearLimitThreshold, 95)
    }

    /// An account set before there were several levels has its one; the
    /// list keeps the user's order, clamps, stops at three, and writes its
    /// first level back to the old key.
    func testNearLimitLevelsStartFromTheOldThresholdAndStopAtThree() {
        let p = prefs("a")
        p.nearLimitThreshold = 70
        XCTAssertEqual(p.nearLimitThresholds, [70])
        p.nearLimitThresholds = [90, 40, 75, 85]
        XCTAssertEqual(p.nearLimitThresholds, [90, 50, 75])
        XCTAssertEqual(p.nearLimitThreshold, 90)
    }

    func testAheadOfPaceWarnsOncePerWindowAndClearsWithTheAccount() {
        let p = prefs("a")
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(p.aheadOfPaceWarned(for: .weekly))
        p.setAheadOfPaceWarned(reset, for: .weekly)
        XCTAssertEqual(p.aheadOfPaceWarned(for: .weekly), reset)
        XCTAssertNil(p.aheadOfPaceWarned(for: .session))
        p.clear()
        XCTAssertNil(p.aheadOfPaceWarned(for: .weekly))
    }

    func testClearRemovesOnlyThisAccountsKeys() {
        let a = prefs("a"), b = prefs("b")
        a.setEnabled(true, .nearLimit)
        a.setEnabled(true, for: .session)
        a.reauthAlertDelivered = true
        b.setEnabled(true, .nearLimit)
        a.peakEnabled = true

        a.clear()

        XCTAssertFalse(a.isEnabled(.nearLimit))
        XCTAssertFalse(a.isEnabled(for: .session))
        XCTAssertFalse(a.reauthAlertDelivered)
        XCTAssertTrue(a.isEnabled(.reauth), "back to the default, not forced off")
        XCTAssertTrue(b.isEnabled(.nearLimit), "the other account is untouched")
        XCTAssertTrue(b.peakEnabled, "the global peak toggle has no account suffix and survives")
    }
}
