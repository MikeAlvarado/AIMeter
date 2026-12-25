import SwiftUI
import WatchKit

/// The Watch app: what the iPhone last fetched, for every account, and a
/// Refresh that asks the iPhone. No credentials, no fetching of its own;
/// see "Apple Watch" in the repo-root CLAUDE.md.
@main
struct AIMeterWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @State private var store = WatchStore.shared

    var body: some Scene {
        WindowGroup {
            WatchContentView()
                .environment(store)
                .tint(Theme.accent)
        }
    }
}

/// Background refresh: every half hour, if what the Watch holds is older
/// than that, it asks the iPhone (which `sendMessage` wakes in the
/// background when it isn't running).
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WatchStore.scheduleBackgroundRefresh()
    }

    /// The refresh's task completes once the iPhone answered (or
    /// couldn't): watchOS suspends the app when it completes, and until
    /// 4.5.1 it completed as the message left, so the reply never landed.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            guard task is WKApplicationRefreshBackgroundTask else {
                task.setTaskCompletedWithSnapshot(false)
                continue
            }
            WatchStore.scheduleBackgroundRefresh()
            let finish = CompletionBox(task)
            Task { @MainActor in
                WatchStore.shared.requestRefreshIfStale { finish.complete() }
            }
        }
    }
}

/// The task, carried to the main actor and completed once.
private final class CompletionBox: @unchecked Sendable {
    private let task: WKRefreshBackgroundTask

    init(_ task: WKRefreshBackgroundTask) {
        self.task = task
    }

    func complete() {
        task.setTaskCompletedWithSnapshot(false)
    }
}
