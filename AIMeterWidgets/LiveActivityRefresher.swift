#if os(iOS)
import WidgetKit

/// The widget extension's half of `RefreshLiveActivityIntent`
/// (`Shared/`). iOS runs a `LiveActivityIntent` in the app's process
/// (`AIMeter/Intents/LiveActivityRefresher.swift`), so this isn't
/// expected to run; if it ever does, it does what this process can: the
/// widgets' own refresh, since only the app can update an activity.
enum LiveActivityRefresher {
    static func refresh(accountID: String) async {
        _ = await WidgetRefresher.refreshNow(accountID: accountID)
        WidgetReload.all()
    }
}
#endif
