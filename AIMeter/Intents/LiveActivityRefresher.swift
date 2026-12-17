#if os(iOS)
import Foundation
import UsageKit

/// The app's half of `RefreshLiveActivityIntent` (`Shared/`): one
/// account's fetch, whose `RefreshService` pipeline updates the running
/// activity like any other fetch. Through the live model when there is
/// one, so its cards and the Watch follow; else (the app launched in the
/// background for the tap) the account's own `RefreshService`, the way
/// `UsageModel.refreshAllInBackground` does. At most one every 15 s per
/// account, so a few taps on the Lock Screen are one fetch (and one
/// token rotation), as the Mac's island and popover do on opening.
enum LiveActivityRefresher {
    static let minimumInterval: TimeInterval = 15
    private static var lastRefresh: [String: Date] = [:]

    /// Pure, for the tests: whether a tap at `now` fetches, given when
    /// that account last did through here.
    static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= minimumInterval
    }

    static func refresh(accountID: String, now: Date = Date()) async {
        guard isDue(last: lastRefresh[accountID], now: now) else { return }
        lastRefresh[accountID] = now
        if let model = AppEnvironment.shared {
            // Demo mode fetches nothing (`UsageModel.fetch`).
            await model.refresh(accountID: accountID)
            return
        }
        guard let registry = AccountRegistryStore(suiteName: AppConfig.appGroupID),
              let account = registry.account(for: accountID) else { return }
        var service = RefreshService(account: account)
        // In the background `Activity.request` is refused; the running
        // activity's update still goes through.
        service.allowsLiveActivityStart = false
        let label = registry.accounts().count > 1 ? account.displayName : nil
        if (try? await service.refresh(accountLabel: label)) != nil {
            WidgetReload.all()
        }
    }
}
#endif
