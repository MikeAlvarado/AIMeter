import CoreGraphics
import Foundation

extension NotchIslandClearance {
    /// What the Accessibility reads found, kept so that each is made once
    /// and again only when something changed. macOS 27.3 names in the menu
    /// bar every app that reads another through Accessibility, for 15 s
    /// after each read and in its list for far longer (measured), so a
    /// read on a timer or at every app switch kept AIMeter there all day.
    ///
    /// The status items are read whole from one process and again when an
    /// app that may have one launches, when one that has one quits, or
    /// after `maxAge`; an app's menus, the first time it comes forward. In
    /// memory only, and forgotten when the island's place changes. Pure.
    struct Memory {
        /// How long the status items stand with nothing announcing a
        /// change: one whose width changes moves its neighbors silently.
        static let maxAge: TimeInterval = 12 * 3600
        /// How soon to ask again when the menu bar didn't answer.
        static let retryAfter: TimeInterval = 10 * 60
        /// An app still launching may report no menus yet, and one without
        /// any never will.
        static let maxMenuReads = 3

        private struct Menus {
            var maxX: CGFloat?
            var reads = 0
        }

        private(set) var statusItemsMinX: CGFloat?
        private var anchor: CGRect?
        private var itemsDueAt = Date.distantPast
        private var appsWithItems: Set<String> = []
        private var appsWithoutItems: Set<String> = []
        private var menus: [String: Menus] = [:]

        /// Another notch, screen or centre line: nothing measured for the
        /// last one holds.
        mutating func place(at anchor: CGRect) {
            guard self.anchor != anchor else { return }
            self = Memory()
            self.anchor = anchor
        }

        /// Whether an answer asked for at `anchor` still applies.
        func isPlaced(at anchor: CGRect) -> Bool { self.anchor == anchor }

        func needsItems(now: Date) -> Bool { now >= itemsDueAt }

        /// A read of the status items is on its way: no second one.
        mutating func willReadItems(now: Date) {
            itemsDueAt = now.addingTimeInterval(Self.maxAge)
        }

        /// `minX` is nil with no item on the island's side; `running` are
        /// the apps open during the read, so those without an item are
        /// known too.
        mutating func readItems(minX: CGFloat?, owners: Set<String>, running: Set<String>) {
            statusItemsMinX = minX
            appsWithItems = owners
            appsWithoutItems.formUnion(running)
            appsWithoutItems.subtract(owners)
        }

        mutating func itemsUnanswered(now: Date) {
            itemsDueAt = now.addingTimeInterval(Self.retryAfter)
        }

        /// Whether the launch may have added a status item.
        mutating func launched(_ app: String) -> Bool {
            guard !appsWithoutItems.contains(app) else { return false }
            itemsDueAt = .distantPast
            return true
        }

        /// Whether the app took a status item with it.
        mutating func quit(_ app: String) -> Bool {
            guard appsWithItems.contains(app) else { return false }
            itemsDueAt = .distantPast
            return true
        }

        func needsMenus(of app: String) -> Bool {
            let known = menus[app] ?? Menus()
            return known.maxX == nil && known.reads < Self.maxMenuReads
        }

        mutating func willReadMenus(of app: String) {
            menus[app, default: Menus()].reads += 1
        }

        mutating func readMenus(of app: String, maxX: CGFloat?) {
            menus[app, default: Menus()].maxX = maxX
        }

        func menusMaxX(of app: String) -> CGFloat? { menus[app]?.maxX }
    }
}
