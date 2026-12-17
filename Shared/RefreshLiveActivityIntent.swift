#if os(iOS)
import AppIntents

/// The Live Activity's refresh button (the Lock Screen and the expanded
/// Dynamic Island): fetch that account now. A `LiveActivityIntent` runs
/// in the app's process, which iOS launches in the background for it if
/// it isn't running, and the app is the only process that can update an
/// activity (`LiveActivityManager`). Declared here because the button
/// (the widget extension) and the perform (the app) need the same type;
/// the work is `LiveActivityRefresher`, one per target: the app's fetches
/// and updates the activity, the extension's only refreshes the widgets.
/// Internal to the button, not a Shortcuts action.
struct RefreshLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Refresh"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Account")
    var accountID: String

    init() {}

    init(accountID: String) {
        self.accountID = accountID
    }

    func perform() async throws -> some IntentResult {
        await LiveActivityRefresher.refresh(accountID: accountID)
        return .result()
    }
}
#endif
