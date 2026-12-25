#if os(macOS)
import SwiftUI
import UsageKit

/// The island's whole SwiftUI tree, built the way boring.notch builds
/// its notch: the window is fixed and never resizes, and the black slab
/// is simply the *natural size of its content* — the bare notch, the
/// wings row, or the row with the body under it — so a level change is
/// one layout change that one spring animates, radii, shadow and all.
/// No measurements go up to the controller and no frames come down:
/// the view owns the motion, the controller owns the level. Drawn in
/// dark `colorScheme` by the controller, so every `Theme` color here is
/// its dark variant on black.
struct NotchIslandRoot: View {
    let state: NotchIslandState
    let actions: NotchIslandActions
    @Environment(UsageModel.self) private var model
    @Environment(PreferencesModel.self) private var prefs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var now = Date()
    /// Bumped to read the slab's frame again (`remeasureDelays`).
    @State private var remeasure = 0
    /// When the slab is read again after a change of level: as the
    /// spring lands, and once more after it, for content measured late.
    private static let remeasureDelays: [Duration] = [.milliseconds(250), .milliseconds(700)]

    /// Inset around the reveal caption.
    static let captionPadding: CGFloat = 16
    static let rootSpace = "notch-island-root"

    var body: some View {
        slab(now: now)
            // What a click on a pet, an account or a control inside reports.
            .environment(\.notchIslandActions, actions)
            // Hidden until hovered, or behind a full-screen app, on a
            // screen without a notch: the collapsed slab slides up past
            // the top edge on the same spring it opens with, and comes
            // back down with the peek — the hover delay after the cursor
            // arrives — or at once when "Peek on hover" is off
            // (`NotchIslandVisibility.isConcealed`).
            .offset(y: state.isConcealed ? -concealDistance : 0)
            .animation(levelAnimation, value: state.isConcealed)
            // The pill floats: its gap to the top edge is transparent and
            // outside the slab, so it is neither hit-tested nor drawn.
            .padding(.top, state.topInset)
            .padding(.bottom, NotchIslandGeometry.shadowPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: .notchCenter, vertical: .top))
            // The root fills the hosting view, so this space is its bounds
            // — what `NotchIslandHostingView.slab` is compared against.
            .coordinateSpace(name: Self.rootSpace)
            // Relative resets tick while open — the one clock the island
            // ever runs, and a sleep rather than a `TimelineView`: swapping
            // the slab in and out of one would change its identity at the
            // very moment it animates.
            .task(id: state.level > .collapsed) {
                guard state.level > .collapsed else { return }
                now = Date()
                while !Task.isCancelled {
                    let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(second: 0), matchingPolicy: .nextTime)
                        ?? Date().addingTimeInterval(60)
                    try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow)))
                    guard !Task.isCancelled else { return }
                    now = Date()
                }
            }
            .environment(\.notchIslandRowScale, state.rowScale)
    }

    /// Far enough up that nothing of the collapsed slab, shadow included,
    /// is left inside the window.
    private var concealDistance: CGFloat {
        state.topInset + state.barHeight + NotchIslandGeometry.shadowPadding
    }

    /// The expanded body's width: the island's, less the surface's inset
    /// on each side (the notch's ears, or the pill's margin).
    private var bodyWidth: CGFloat {
        switch state.mode {
        case .pill: NotchIslandGeometry.expandedWidth - 2 * NotchIslandGeometry.pillOpenInset
        case .notch, .drawn: NotchIslandGeometry.expandedWidth - 2 * NotchIslandGeometry.Radii.open.top
        }
    }

    // MARK: - Slab

    private func slab(now: Date) -> some View {
        let island = NotchIslandModel.current(
            model: model, prefs: prefs, now: now, sessionPick: state.sessionPick,
            primaryID: model.isDemoMode ? state.demoPrimaryID : nil
        )
        let open = state.level > .collapsed
        let expanded = state.level == .expanded
        return VStack(alignment: .notchCenter, spacing: 0) {
            header(island: island)
                // A swipe's turn: the row slides its way and springs back.
                .offset(x: state.nudge)
                .zIndex(2)
            if state.level == .peek, state.isRevealing {
                revealCaption
                    .transition(bodyTransition)
            }
            if expanded {
                ExpandedContent(island: island)
                    .frame(width: bodyWidth)
                    .transition(bodyTransition)
                    .zIndex(1)
            }
        }
        .notchIslandSurface(
            mode: state.mode,
            barHeight: state.barHeight,
            expanded: expanded,
            casts: (open || state.isHovering) && !state.isConcealed
        )
        .animation(levelAnimation, value: state.level)
        .animation(flapAnimation, value: state.isHovering)
        // A session starting or ending grows or shrinks the collapsed
        // island by its two sides, on the opening spring; so does another
        // session taking the lead, or the menu bar leaving its name more
        // or less room.
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0), value: island.sessions.mark)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0), value: island.sessions.count)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0), value: island.sessions.lead?.id)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0), value: island.primaryID)
        // A card growing by a step: the slab grows with it.
        .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: island.sessions.rows.map { $0.turn?.history.count ?? 0 })
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0), value: state.availableWing)
        .contentShape(Rectangle())
        .onHover(perform: actions.hover)
        // A drag across it with the mouse turns it like a swipe; a click
        // opens it (`NotchIslandController+Picks.swift`).
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    if let step = NotchIslandSwipe.step(forDrag: value.translation) { actions.rotate(step) }
                }
        )
        .onTapGesture(perform: actions.tap)
        // The slab's frame in the hosting view's coordinates, for hit
        // testing (`NotchIslandHostingView.slab`), the mouse-shape resample
        // and the pointer tracking on a screen without a notch. Not a
        // preference read with `onPreferenceChange`: on macOS 27 that
        // delivered the default value once and never the slab's real
        // frame (measured — the GeometryReader saw every frame, the
        // controller only ever got .zero, so the open island counted as
        // "outside" the moment the pointer left its top row).
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(Self.rootSpace))
        } action: { frame in
            actions.slabChanged(frame)
        }
        // And again once a change of level has settled: after a click
        // from the peek, the growth of the open body (its accounts, then
        // the sessions' card) reached neither `onGeometryChange` nor a
        // `GeometryReader`'s `onChange` on macOS 27 (measured 2026-12-24:
        // 600 × 225 reported, 600 × 504 drawn), so the footer counted as
        // outside the island: moving to Settings closed it before the
        // click, which then fell through to the window behind. A read
        // keyed to `remeasure` runs whenever it changes, whatever the
        // layout reported.
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: SlabReading(frame: proxy.frame(in: .named(Self.rootSpace)), pass: remeasure)) { _, reading in
                    actions.slabChanged(reading.frame)
                }
            }
        }
        .task(id: state.level) {
            for delay in Self.remeasureDelays {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                remeasure &+= 1
            }
        }
    }

    /// The top row: collapsed on a notch Mac it is a clear rect the notch's
    /// size (black on black, invisible, the slab *is* the notch) that
    /// swells by `hoverFlap` while the cursor rests on it, or, while a
    /// Claude Code session works, waits or just finished, the session's
    /// mark and count either side of the notch; from the peek on, the
    /// wings. The drawn notch has nowhere to hide its row, so it always
    /// shows it.
    @ViewBuilder
    private func header(island: NotchIslandModel) -> some View {
        switch state.mode {
        case .notch(let notch):
            // With a Claude Code session at work the peek shows that
            // session, without one the figures: one or the other.
            let sessionsShown = island.sessions.mark != nil
            if state.level == .expanded || (state.level == .peek && !sessionsShown) {
                CollapsedRow(island: island, mode: state.mode, notchWidth: notch.width, barHeight: state.barHeight,
                             fill: state.level == .expanded ? bodyWidth : nil)
                    .frame(height: state.barHeight)
                    .transition(.notchSwap)
            } else if sessionsShown {
                let flap = state.level == .collapsed && state.isHovering ? NotchIslandGeometry.hoverFlap : .zero
                SessionWings(sessions: island.sessions, notchWidth: notch.width, extraWidth: flap.width,
                             barHeight: state.barHeight, peeking: state.level == .peek,
                             availableWing: state.availableWing)
                    .frame(height: state.barHeight + flap.height)
                    .transition(.notchSwap)
            } else {
                let flap = state.isHovering ? NotchIslandGeometry.hoverFlap : .zero
                Color.clear
                    .frame(
                        width: max(0, state.closedWidth - 2 * NotchIslandGeometry.Radii.closed.top) + flap.width,
                        height: state.barHeight + flap.height
                    )
                    .alignmentGuide(.notchCenter) { $0.width / 2 }
            }
        case .drawn, .pill:
            CollapsedRow(island: island, mode: state.mode, barHeight: state.barHeight,
                         fill: state.level == .expanded ? bodyWidth : nil,
                         availableWing: state.availableWing)
                .frame(height: state.barHeight)
        }
    }

    // MARK: - Motion

    /// boring.notch's pair: a touch of overshoot on the way open, none on
    /// the way shut. Nothing under Reduce Motion.
    private var levelAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return state.level > .collapsed
            ? .spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
            : .spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)
    }

    /// The hover flap and the shadow: quick, slightly bouncy.
    private var flapAnimation: Animation? {
        reduceMotion ? nil : .interactiveSpring(response: 0.38, dampingFraction: 0.8, blendDuration: 0)
    }

    /// How the body (and the reveal caption) comes and goes: scaled from
    /// the top and faded, on its own smooth curve, so it reads as
    /// unfolding out of the bar while the slab grows under it.
    private var bodyTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .scale(scale: 0.8, anchor: .top)
            .combined(with: .opacity)
            .animation(.smooth(duration: 0.35))
    }

    /// The first-run caption under the open wings: one line saying what
    /// the island is and how it opens.
    private var revealCaption: some View {
        Text("AIMeter lives in the notch now. Rest the cursor here to peek, click to open.")
            .font(.system(size: 11))
            .foregroundStyle(NotchIslandStyle.reset)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: NotchIslandGeometry.expandedWidth - 2 * Self.captionPadding)
            .fixedSize()
            .padding(.horizontal, Self.captionPadding)
            .padding(.top, 2)
            .padding(.bottom, 10)
    }
}

/// The island's type and colors — white at the reference's opacities on
/// pure black, the app's two accent colors (dark variants) for figures.
enum NotchIslandStyle {
    static let label = Color.white.opacity(0.82)
    static let reset = Color.white.opacity(0.5)
    static let separator = Color.white.opacity(0.22)
    static let track = Color.white.opacity(0.14)
    static let hairline = Color.white.opacity(0.08)
    static let control = Color.white.opacity(0.85)

    static func font(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold, design: .monospaced).monospacedDigit()
    }

    /// The usage levels' colors, except a brighter yellow: on pure black
    /// the cards' warm yellow reads dull.
    static func tint(_ tint: NotchIslandModel.Tint) -> Color {
        tint == .warning ? Theme.islandWarning : tint.color
    }
}

extension NotchIslandModel {
    /// The live island, from the model and the preferences — what the
    /// panel draws and what Settings previews, so the preview is the
    /// truth (the same rule as `MenuBarLabelModel.current`). The panel
    /// adds what the user picked for its sneak: a session, and in demo
    /// mode an account (`primaryID`; otherwise the stored one).
    static func current(
        model: UsageModel,
        prefs: PreferencesModel,
        now: Date = Date(),
        layout: NotchIslandLayout? = nil,
        sessionPick: SessionPick? = nil,
        primaryID: String? = nil
    ) -> NotchIslandModel {
        // The demo is where the store and site captures come from: it
        // shows its own fabricated sessions (`DemoSessions`), and no real
        // session (or its name) ever shows in it.
        // Discreet mode: no session at all, and only the accounts it
        // leaves (`UsageModel.glanceAccounts`).
        let source: (sessions: [ClaudeCodeSessionActivity], justFinished: ClaudeCodeSessionActivity?) =
            !prefs.claudeSessionsEnabled || prefs.discreetMode ? ([], nil)
            : model.isDemoMode ? (DemoSessions.shared.sessions, DemoSessions.shared.justFinished)
            : (ClaudeSessionMonitor.shared.sessions, ClaudeSessionMonitor.shared.justFinished)
        return NotchIslandModel(
            accounts: model.glanceAccounts(prefs).map { usage in
                AccountInput(
                    account: usage.account,
                    snapshot: usage.snapshot,
                    needsReauthentication: usage.needsReauthentication,
                    isOffline: usage.isOffline,
                    lastError: usage.lastError,
                    isRefreshing: usage.isRefreshing
                )
            },
            primaryID: primaryID ?? prefs.primaryAccountID,
            displayMode: prefs.displayMode,
            resetStyle: prefs.resetStyle,
            modelSlotFallback: prefs.modelSlotFallback,
            showCreditsAmount: prefs.showCreditsAmount,
            usageColors: prefs.usageColors,
            metrics: prefs.notchIslandMetrics,
            glanceMetric: prefs.glanceMetric,
            layout: layout ?? prefs.notchIslandLayout,
            incident: model.activeIncident.map { incident in
                let name = ProviderCatalog.displayName(for: incident.providerID)
                let what = incident.status.incidentTitle ?? incident.status.description
                return String(localized: "\(name) reports an incident: \(what)")
            },
            sessions: source.sessions,
            justFinished: source.justFinished,
            sessionPets: prefs.claudeSessionsPets,
            sessionNames: prefs.claudeSessionsShowsName,
            sessionPick: sessionPick,
            askedAt: model.isDemoMode ? [:] : ClaudeSessionMonitor.shared.askedAt,
            now: now
        )
    }
}
/// The slab's frame and the pass it was read on, so a new pass reports it
/// even unchanged.
private struct SlabReading: Equatable {
    let frame: CGRect
    let pass: Int
}
#endif
