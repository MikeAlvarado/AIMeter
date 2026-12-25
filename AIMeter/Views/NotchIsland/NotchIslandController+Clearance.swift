#if os(macOS)
import AppKit
import ApplicationServices

/// The menu bar's own items, so the collapsed island's session name never
/// covers them (`NotchIslandClearance`), beside a real notch or in the
/// drawn notch's or the pill's row. The status items on the right come
/// from the public window list where each is a window of its own (macOS 26
/// and earlier, no permission), and from the Accessibility API on macOS
/// 27, where `MenuBarAgent` draws every status item and its own windows
/// hold a slot for each, whichever app it belongs to. The open app's menu
/// titles on the left come from the Accessibility API too.
///
/// Those reads need "Avoid covering the menu bar" on and the permission,
/// and each one puts AIMeter in macOS 27.3's privacy indicator, so they
/// are as few as they can be: one system process for every status item
/// (never each app), the open app for its menus, each kept in
/// `NotchIslandClearance.Memory` until something changes, and nothing on a
/// timer. They run on their own queue, since a process that doesn't
/// answer would otherwise hold the main thread to the timeout. Nothing is
/// ever read but those frames.
extension NotchIslandController {
    /// Where the Accessibility reads run, one at a time.
    private static let clearanceQueue = DispatchQueue(label: "com.mikealvarado.aimeter.notch-clearance", qos: .utility)
    /// The process that draws the menu bar since macOS 27.
    private static let menuBarAgent = "com.apple.MenuBarAgent"

    /// Publishes how wide each wing may grow, from what is known, reading
    /// only what isn't: on every relocation (screen, Space, wake, a
    /// preference write), app switch, and the launches and quits that may
    /// change the status items.
    func refreshClearance() {
        // Only a session's name beside the notch reads the clearance: with
        // no name to show (or the island stopped, and a delayed check from
        // before still landing), nothing is measured.
        guard isRunning, let screen, let prefs, prefs.claudeSessionsEnabled, prefs.claudeSessionsShowsName else {
            clearance = NotchIslandClearance.Memory()
            if state.availableWing != nil { state.availableWing = nil }
            return
        }
        // Without the permission, a change to the Accessibility list
        // (`com.apple.accessibility.api`, observed in `observe()`) comes
        // back here, so one given in System Settings is noticed at once.
        guard prefs.claudeSessionsAvoidsMenus, AccessibilityAccess.check(prefs: prefs) == .granted else {
            clearance = NotchIslandClearance.Memory()
            publishClearance(menusMaxX: nil)
            return
        }
        // The notch, or the centre line a drawn row is centred on.
        let notch = NotchIslandClearance.anchor(mode: state.mode, screen: screen)
        clearance.place(at: notch)
        let now = Date()
        if clearance.needsItems(now: now),
           let agent = NSRunningApplication.runningApplications(withBundleIdentifier: Self.menuBarAgent).first?.processIdentifier {
            clearance.willReadItems(now: now)
            Self.clearanceQueue.async { [weak self] in
                let slots = Self.statusItemSlots(of: agent)
                Task { @MainActor [weak self] in self?.received(slots: slots, notch: notch) }
            }
        }
        if let app = NSWorkspace.shared.frontmostApplication, clearance.needsMenus(of: app.clearanceID) {
            let id = app.clearanceID
            let pid = app.processIdentifier
            clearance.willReadMenus(of: id)
            Self.clearanceQueue.async { [weak self] in
                let menus = Self.menuFrames(of: pid)
                Task { @MainActor [weak self] in
                    guard let self, self.clearance.isPlaced(at: notch) else { return }
                    self.clearance.readMenus(of: id, maxX: NotchIslandClearance.menusMaxX(menus, notch: notch))
                    self.publishKnownClearance()
                }
            }
            // The wings keep their width until the answer, rather than
            // growing over menus not measured yet.
            return
        }
        publishKnownClearance()
    }

    private func received(slots: [StatusItemSlot], notch: CGRect) {
        guard clearance.isPlaced(at: notch), let bar = menuBar else { return }
        guard !slots.isEmpty else {
            clearance.itemsUnanswered(now: Date())
            return
        }
        let minX = NotchIslandClearance.statusItemsMinX(
            items: slots.map(\.frame), notch: notch, menuBarTop: bar.top, menuBarHeight: bar.height
        )
        // macOS's privacy indicator comes and goes with nothing to say so:
        // its room is kept whether it shows now or not.
        let indicator = NotchIslandClearance.PrivacyIndicator.find(
            in: slots.filter(\.drawnByMenuBar).map(\.frame), notch: notch, menuBarTop: bar.top, menuBarHeight: bar.height
        )
        clearance.readItems(
            minX: NotchIslandClearance.PrivacyIndicator.spared(statusItemsMinX: minX, indicator: indicator),
            owners: Set(slots.compactMap { NSRunningApplication(processIdentifier: $0.owner)?.clearanceID }),
            running: Set(NSWorkspace.shared.runningApplications.map(\.clearanceID))
        )
        publishKnownClearance()
    }

    private func publishKnownClearance() {
        publishClearance(menusMaxX: NSWorkspace.shared.frontmostApplication.flatMap { clearance.menusMaxX(of: $0.clearanceID) })
    }

    private func publishClearance(menusMaxX: CGFloat?) {
        guard let screen, let bar = menuBar else { return }
        let notch = NotchIslandClearance.anchor(mode: state.mode, screen: screen)
        let fromWindows = NotchIslandClearance.statusItemsMinX(
            Self.onScreenWindows(), notch: notch, menuBarTop: bar.top, menuBarHeight: bar.height
        )
        let wing = NotchIslandClearance.availableWing(
            notch: notch,
            menusMaxX: menusMaxX,
            statusItemsMinX: [fromWindows, clearance.statusItemsMinX].compactMap { $0 }.min(),
            ear: NotchIslandClearance.ear(mode: state.mode, barHeight: state.barHeight)
        )
        if state.availableWing != wing { state.availableWing = wing }
    }

    /// The island's menu bar, its top in the window list's coordinates.
    private var menuBar: (top: CGFloat, height: CGFloat)? {
        guard let screen else { return nil }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        return (primaryTop - screen.frame.maxY, screen.safeTop)
    }

    /// An app came forward: at once with menus already measured, else a
    /// moment later, once they have settled.
    func clearanceAppActivated() {
        guard let app = NSWorkspace.shared.frontmostApplication, clearance.needsMenus(of: app.clearanceID) else {
            refreshClearance()
            return
        }
        scheduleClearance(after: .milliseconds(400))
    }

    /// A launched app can take a few seconds to put its status item up.
    func clearanceAppLaunched(_ app: NSRunningApplication?) {
        guard let app, app.activationPolicy != .prohibited, clearance.launched(app.clearanceID) else { return }
        scheduleClearance(after: .seconds(5))
    }

    func clearanceAppQuit(_ app: NSRunningApplication?) {
        guard let app, clearance.quit(app.clearanceID) else { return }
        scheduleClearance(after: .milliseconds(400))
    }

    func scheduleClearance(after delay: Duration) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            self?.refreshClearance()
        }
    }

    /// Every on-screen window's frame and level, no names (those would
    /// need the Screen Recording permission).
    private static func onScreenWindows() -> [NotchIslandClearance.Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return NotchIslandClearance.Window(frame: frame, layer: layer)
        }
    }

    /// The frames of an app's menu titles, as the Accessibility API
    /// reports them; empty without an answer within a quarter of a second.
    nonisolated private static func menuFrames(of pid: pid_t) -> [CGRect] {
        limitAccessibilityWaits()
        guard let bar = attribute(kAXMenuBarAttribute, of: AXUIElementCreateApplication(pid)),
              CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let titles = attribute(kAXChildrenAttribute, of: bar as! AXUIElement) as? [AXUIElement] else { return [] }
        return titles.compactMap(frame(of:))
    }

    /// One status item's place in the menu bar, and the process it
    /// belongs to.
    struct StatusItemSlot: Sendable {
        let frame: CGRect
        let owner: pid_t
        /// No app's item inside: one of the system's own, or its privacy
        /// indicator.
        let drawnByMenuBar: Bool
    }

    /// Every status item, from the windows of the process that draws them
    /// (one per display, each item a direct child). Another app's item is
    /// its own element inside the slot: only which process it belongs to
    /// is taken from it, which asks that app nothing.
    nonisolated private static func statusItemSlots(of agent: pid_t) -> [StatusItemSlot] {
        limitAccessibilityWaits()
        let element = AXUIElementCreateApplication(agent)
        let windows = attribute(kAXWindowsAttribute, of: element) as? [AXUIElement] ?? []
        return windows.flatMap { attribute(kAXChildrenAttribute, of: $0) as? [AXUIElement] ?? [] }.compactMap { slot in
            guard let frame = frame(of: slot) else { return nil }
            let inside = (attribute(kAXChildrenAttribute, of: slot) as? [AXUIElement])?.first
            var owner = agent
            if let inside { AXUIElementGetPid(inside, &owner) }
            return StatusItemSlot(frame: frame, owner: owner, drawnByMenuBar: owner == agent)
        }
    }

    /// A quarter of a second for every Accessibility read this app makes,
    /// the menu bar's items included: a timeout set on an app's element
    /// alone left the reads of its children to the default of several
    /// seconds, and one app that doesn't answer held the queue that long.
    nonisolated private static func limitAccessibilityWaits() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
    }

    nonisolated private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: element),
              let size = attribute(kAXSizeAttribute, of: element),
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        return CGRect(origin: origin, size: extent)
    }

    nonisolated private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

private extension NSRunningApplication {
    /// What the clearance remembers an app by.
    var clearanceID: String { bundleIdentifier ?? "pid.\(processIdentifier)" }
}
#endif
