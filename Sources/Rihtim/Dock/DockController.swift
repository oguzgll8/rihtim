import AppKit

/// One dock on one screen edge: panel + edge trigger + the auto-hide state machine.
///
/// Auto-hide rules (event driven, no polling):
/// - hidden: only the 2 pt trigger strip is on screen. Mouse rest (revealDelay) or a file drag reveals.
///   Edges shared with the menu bar (top) or the macOS Dock get no strip (it would swallow their
///   clicks): a pointer watcher looks at the outermost 2 pt band instead and needs a longer rest.
/// - shown: global + local mouse monitors exist only in this state; leaving the hot zone starts a
///   hideDelay timer, which re-checks the real pointer position and holds before hiding.
/// - every animation completion reconciles with `NSEvent.mouseLocation`, so the dock can never stay
///   stuck visible or hidden because a tracking event was missed.
final class DockController {
    enum Visibility { case hidden, showing, shown, hiding }

    private(set) var def: DockDef
    let panel = DockPanel()
    let view: DockView
    private var trigger: EdgeTriggerWindow
    private(set) var screen: NSScreen?
    private(set) var geometry: DockGeometry?
    private(set) var visibility: Visibility = .hidden

    private var tornDown = false
    private var screenMissing = false
    private var fullscreenSuppressed = false
    /// Hidden with ⌥⌘D although auto-hide is off: behaves like auto-hide until toggled back.
    private var userHidden = false
    /// Revealed with ⌥⌘D: stays until the pointer has visited and left it (or toggled again).
    private var sticky = false
    private var visitedSinceReveal = false
    private var localHolds = 0
    private var revealWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var monitors: [Any] = []
    private var animGen = 0
    private var revealDelay: Double
    private var hideDelay: Double
    private var globalKey: GlobalKey
    /// As set by the user; the dock may draw smaller icons to fit (`geometry.metrics`).
    private var wantedMetrics: DockMetrics
    private var motionFactor: Double
    private var hotKeyAutoHideAfter: Double
    private var stickyWork: DispatchWorkItem?
    /// Pointer watcher for edges without a trigger window (see `DockGeometry.triggerUsesWatcher`).
    private var edgeWatch: [Any] = []
    private var peeks: [UUID: DockPeekPanel] = [:]
    /// The running hide came from the auto-hide timer: the pointer coming back turns it around.
    private var reversibleHide = false
    /// While fullscreen-suppressed: re-checks when the pointer reaches this dock's edge, so a missed
    /// "fullscreen ended" moment (no app/space notification afterwards) can't keep the dock away.
    private var fullscreenWatch: [Any] = []
    private var lastFullscreenCheck = Date.distantPast
    private(set) var badgesEnabled: Bool

    /// Global settings that change how the dock is drawn.
    private struct GlobalKey: Equatable {
        var showLabels: Bool, magnification: Bool, background: BackgroundStyle, appearance: AppearanceMode, turkish: Bool
        init(_ s: AppSettings) {
            showLabels = s.showLabels; magnification = s.magnification
            background = s.background; appearance = s.appearance; turkish = Lang.isTurkish
        }
    }

    var suppressed: Bool { tornDown || screenMissing || fullscreenSuppressed }
    var autoHideActive: Bool { !DockManager.shared.debugPinned && (def.autoHide || userHidden) }
    var isShown: Bool { visibility == .shown || visibility == .showing }
    var isAvailable: Bool { !suppressed }
    var isHeld: Bool { localHolds > 0 || DockManager.shared.isHeldGlobally }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(def: DockDef, settings s: AppSettings) {
        self.def = def
        self.revealDelay = s.revealDelay
        self.hideDelay = s.hideDelay
        self.globalKey = GlobalKey(s)
        self.motionFactor = s.motionSpeed.factor
        self.hotKeyAutoHideAfter = s.hotKeyAutoHideAfter
        self.badgesEnabled = s.showBadges
        wantedMetrics = DockController.metrics(def, s)
        view = DockView(metrics: wantedMetrics)
        view.motionFactor = CGFloat(s.motionSpeed.factor)
        trigger = EdgeTriggerWindow(edge: def.edge)
        trigger.controller = self
        view.controller = self
        panel.contentView = view
        panel.appearance = Theme.appearance(for: def.style)
        panel.setBehavior(hideInFullscreen: def.hideInFullscreen)
        view.style = def.style
        view.setItems(def.items, metrics: view.metrics)
        panel.onResignKey = { [weak self] in self?.keyboardLost() }
        relayout()
        if !suppressed {
            if autoHideActive { enterHidden() } else { reveal() }
        }
    }

    static func metrics(_ d: DockDef, _ s: AppSettings) -> DockMetrics {
        DockMetrics(edge: d.edge, icon: CGFloat(max(24, min(128, d.iconSize))), labels: s.showLabels, magnify: s.magnification)
    }

    func teardown() {
        tornDown = true
        endKeyboard(returnFocus: false)
        cancelReveal(); cancelHide(); removeMonitors(); removeEdgeWatch(); removeFullscreenWatch(); cancelSticky()
        animGen += 1
        visibility = .hidden
        removePeeks()
        view.teardownWidgets()
        if let id = GroupPanelController.shared.itemID, def.items.contains(where: { $0.id == id }) { GroupPanelController.shared.close() }
        panel.orderOut(nil); trigger.orderOut(nil)
        panel.close(); trigger.close()
        DockManager.shared.dockVisibilityChanged()
    }

    // MARK: Settings

    func update(def new: DockDef, settings s: AppSettings) {
        let old = def
        def = new
        revealDelay = s.revealDelay
        hideDelay = s.hideDelay
        motionFactor = s.motionSpeed.factor
        view.motionFactor = CGFloat(motionFactor)
        hotKeyAutoHideAfter = s.hotKeyAutoHideAfter
        if badgesEnabled != s.showBadges {
            badgesEnabled = s.showBadges
            view.applyAppBadges(DockBadgeMonitor.shared.labels(enabled: badgesEnabled))
        }
        let newKey = GlobalKey(s)
        let m = DockController.metrics(new, s)
        let keyChanged = newKey != globalKey
        globalKey = newKey

        let orderOnly = old.items != new.items && Set(old.items.map(\.id)) == Set(new.items.map(\.id)) && m == wantedMetrics
        if old.items != new.items || m != wantedMetrics || keyChanged {
            view.setItems(new.items, metrics: m == wantedMetrics ? view.metrics : m)
            wantedMetrics = m
        }
        view.style = new.style
        view.updateBadges()
        if keyChanged || old.style != new.style {
            panel.appearance = Theme.appearance(for: new.style)
            view.refreshItemStates()
        }
        if old.hideInFullscreen != new.hideInFullscreen { panel.setBehavior(hideInFullscreen: new.hideInFullscreen) }
        if old.edge != new.edge {
            trigger.close()
            trigger = EdgeTriggerWindow(edge: new.edge)
            trigger.controller = self
        }
        relayout(animated: orderOnly)
        if old.autoHide != new.autoHide || old.edge != new.edge {
            if !new.autoHide { userHidden = false }
            if autoHideActive { reconcile() } else { reveal() }
        }
        if old.hideInFullscreen != new.hideInFullscreen || old.screenID != new.screenID { updateFullscreen() }
        updatePeeks()
    }

    // MARK: Geometry

    func relayout(animated: Bool = false) {
        guard let s = DockScreens.screen(for: def.screenID) else {
            if !screenMissing {
                NSLog("Rıhtım: screen \(def.screenID ?? "main") for dock “\(def.name)” is gone; hiding it until it returns")
                screenMissing = true
                forceHidden()
            }
            return
        }
        let cameBack = screenMissing
        screenMissing = false
        screen = s
        var g = DockGeometry.compute(metrics: wantedMetrics, kinds: view.cells.map(\.kind), screen: s, position: CGFloat(def.position))
        if g.metrics != view.metrics { view.setItems(def.items, metrics: g.metrics) }
        // Content change while visible: keep a panel that still fits so cells glide instead of jumping.
        if animated, let old = geometry?.panelFrame, old.contains(g.minPanelFrame),
           def.edge.isVertical ? (old.minX == g.panelFrame.minX && old.width == g.panelFrame.width)
                               : (old.minY == g.panelFrame.minY && old.height == g.panelFrame.height) {
            g.panelFrame = old
        }
        let panelMoved = geometry?.panelFrame != g.panelFrame
        geometry = g
        if panelMoved { panel.setFrame(g.panelFrame, display: false) }
        view.frame = NSRect(origin: .zero, size: g.panelFrame.size)
        view.apply(geometry: g, position: CGFloat(def.position), animated: animated && !panelMoved)
        trigger.setFrame(g.triggerFrame, display: false)
        if visibility == .hidden || visibility == .hiding {
            if visibility == .hidden { view.slider.setFrameOrigin(view.hiddenOffset()) }
        } else if visibility == .shown {
            view.slider.setFrameOrigin(.zero)
        }
        warnAboutNativeDock(screen: s)
        if visibility == .hidden { showTriggerIfNeeded() }
        if cameBack {
            NSLog("Rıhtım: screen for dock “\(def.name)” is back")
            if autoHideActive { enterHidden() } else { reveal() }
        }
    }

    private static var warned = Set<String>()
    private func warnAboutNativeDock(screen s: NSScreen) {
        guard DockScreens.nativeDockEdge == def.edge else { return }
        let key = "\(def.id)-\(def.edge.rawValue)"
        guard !DockController.warned.contains(key) else { return }
        DockController.warned.insert(key)
        if DockScreens.nativeDockAutoHides {
            NSLog("Rıhtım: the macOS Dock auto-hides on the same edge (\(def.edge.rawValue)); both docks will react to that edge. Consider another edge.")
        } else {
            NSLog("Rıhtım: the macOS Dock is on the same edge (\(def.edge.rawValue)); Rıhtım sits next to it (visibleFrame).")
        }
    }

    /// Display configuration changed / woke up: rebuild the trigger window and reposition.
    func screensChanged() {
        trigger.orderOut(nil)
        trigger.close()
        trigger = EdgeTriggerWindow(edge: def.edge)
        trigger.controller = self
        geometry = nil
        relayout()
        resetVisibility()
        updateFullscreen()
    }

    // MARK: Visibility

    func reveal(animated: Bool = true) {
        cancelReveal()
        reversibleHide = false
        guard !suppressed, geometry != nil else { return }
        if isShown { cancelHide(); if autoHideActive { installMonitors() }; return }
        // Apps launched/quit while hidden: rebuild the open-apps section before sliding in.
        if view.refreshRunningApps() { relayout() }
        guard !suppressed, geometry != nil else { return }
        let from = visibility
        visibility = .showing
        visitedSinceReveal = false
        animGen += 1
        let gen = animGen
        view.refreshItemStates()
        trigger.orderOut(nil)
        removeEdgeWatch()
        removePeeks()
        view.setWidgetsActive(true)
        if from == .hidden {
            view.slider.setFrameOrigin(reduceMotion ? .zero : view.hiddenOffset())
            panel.alphaValue = reduceMotion ? 0 : 1
        }
        panel.orderFrontRegardless()
        if autoHideActive { installMonitors() }
        DockManager.shared.dockVisibilityChanged()
        let done = { [weak self] in
            guard let self, gen == self.animGen else { return }
            self.visibility = .shown
            self.view.slider.layer?.removeAnimation(forKey: "slide")
            self.view.slider.setFrameOrigin(.zero)
            self.panel.alphaValue = 1
            self.reconcile()
        }
        guard animated else { done(); return }
        settleIfStuck(gen, done)
        if reduceMotion {
            view.slider.setFrameOrigin(.zero)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2 * motionFactor
                panel.animator().alphaValue = 1
            }, completionHandler: done)
        } else {
            panel.alphaValue = 1
            slide(to: .zero, revealing: true, completion: done)
        }
    }

    func hide(animated: Bool = true) {
        cancelHide(); cancelReveal(); cancelSticky()
        endKeyboard()
        guard isShown else { reversibleHide = false; return }
        visibility = .hiding
        sticky = false
        animGen += 1
        let gen = animGen
        view.clearHover(animated: false)
        DockHoverBubble.shared.hide()
        let done = { [weak self] in
            guard let self, gen == self.animGen else { return }
            self.enterHidden()
            self.reconcile()
        }
        guard animated else { done(); return }
        settleIfStuck(gen, done)
        if reduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2 * motionFactor
                panel.animator().alphaValue = 0
            }, completionHandler: done)
        } else {
            slide(to: view.hiddenOffset(), revealing: false, completion: done)
        }
    }

    /// Safety net: if an animation's completion never arrives (window server hiccup, display sleep
    /// mid-slide), finish the transition anyway instead of staying half-shown / half-hidden.
    private func settleIfStuck(_ gen: Int, _ done: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0 * motionFactor + 0.5) { [weak self] in
            guard let self, gen == self.animGen, self.visibility == .showing || self.visibility == .hiding else { return }
            NSLog("Rıhtım: dock “\(self.def.name)” animation did not finish; settling \(self.visibility)")
            done()
        }
    }

    /// Moves the content to `target` from wherever it is on screen right now (so an interrupted
    /// reveal/hide turns around smoothly). Reveal: critically damped spring (no overshoot, no
    /// glitch at the edge). Hide: short ease-in. Durations follow settings.motionSpeed.
    private func slide(to target: NSPoint, revealing: Bool, completion: @escaping () -> Void) {
        let slider = view.slider
        guard let layer = slider.layer else { slider.setFrameOrigin(target); completion(); return }
        let from = layer.presentation()?.position ?? layer.position
        layer.removeAnimation(forKey: "slide")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slider.setFrameOrigin(target)
        CATransaction.commit()
        let to = layer.position
        guard from != to else { completion(); return }
        let anim: CABasicAnimation
        if revealing {
            let spring = CASpringAnimation(perceptualDuration: 0.3 * motionFactor, bounce: 0)
            spring.duration = spring.settlingDuration
            anim = spring
        } else {
            anim = CABasicAnimation()
            anim.duration = 0.2 * motionFactor
            anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.85, 0.55)
        }
        anim.keyPath = "position"
        anim.fromValue = NSValue(point: from)
        anim.toValue = NSValue(point: to)
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        layer.add(anim, forKey: "slide")
        CATransaction.commit()
    }

    /// Settle in the hidden state immediately (no animation).
    private func enterHidden() {
        endKeyboard(returnFocus: false)   // ordering the panel out gives the keys back
        animGen += 1
        visibility = .hidden
        reversibleHide = false
        sticky = false
        cancelSticky()
        panel.orderOut(nil)
        view.slider.layer?.removeAnimation(forKey: "slide")
        view.slider.setFrameOrigin(view.hiddenOffset())
        panel.alphaValue = 1
        removeMonitors()
        view.setWidgetsActive(false)
        showTriggerIfNeeded()
        updatePeeks()
        DockManager.shared.dockVisibilityChanged()
    }

    /// Screen gone / fullscreen: nothing of this dock on screen.
    private func forceHidden() {
        cancelReveal(); cancelHide()
        enterHidden()
        trigger.orderOut(nil)
        removeEdgeWatch()
        removePeeks()
    }

    private func showTriggerIfNeeded() {
        if autoHideActive && !suppressed && visibility == .hidden {
            // The pointer watcher runs on every edge: on strip edges it backs up the strip (another
            // app's window above it, a missed mouseEntered) at no extra cost (one monitor per dock).
            installEdgeWatch()
            if geometry?.triggerUsesWatcher == true {
                trigger.orderOut(nil)
            } else {
                trigger.orderFrontRegardless()
            }
        } else {
            trigger.orderOut(nil)
            removeEdgeWatch()
        }
    }

    // MARK: Edge watcher (top edge / the macOS Dock's edge; backup on strip edges)

    /// Only mouse-move events, only while hidden: zero cost while the pointer is still.
    private func installEdgeWatch() {
        guard edgeWatch.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.edgeWatchMoved() }) {
            edgeWatch.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.edgeWatchMoved(); return e }) {
            edgeWatch.append(l)
        }
    }

    private func removeEdgeWatch() {
        for m in edgeWatch { NSEvent.removeMonitor(m) }
        edgeWatch.removeAll()
    }

    private var watchDelay: Double { max(revealDelay, 0.3) }

    private func edgeWatchMoved() {
        guard autoHideActive, !suppressed, visibility == .hidden, let g = geometry else { return }
        // The outermost band only (pointer pushed against the edge), a little wider across so the
        // very last pixel row/column counts.
        let band = g.metrics.vertical ? g.triggerFrame.insetBy(dx: -2, dy: 0) : g.triggerFrame.insetBy(dx: 0, dy: -2)
        if band.contains(NSEvent.mouseLocation) {
            scheduleReveal(delay: g.triggerUsesWatcher ? watchDelay : nil)
        } else {
            cancelReveal()
        }
    }

    // MARK: Peeks

    /// Widgets with a `peekView` get a small tile at the edge while this auto-hide dock is hidden.
    func updatePeeks() {
        let want = visibility == .hidden && autoHideActive && !suppressed && geometry != nil
        var used = Set<UUID>()
        if want, let s = screen {
            for c in view.cells {
                guard let id = c.itemID, let w = c.widget, let pv = w.peekView else { continue }
                used.insert(id)
                let r = view.iconRectOnScreen(c)
                let along = def.edge.isVertical ? r.midY : r.midX
                let frame = DockPeekPanel.frame(edge: def.edge, screen: s, along: along)
                let p: DockPeekPanel
                if let existing = peeks[id] { p = existing } else {
                    p = DockPeekPanel()
                    p.host.onClick = { [weak self] in self?.peekClicked(id) }
                    p.host.onHover = { [weak self] inside in self?.peekHovered(id, inside) }
                    peeks[id] = p
                }
                p.host.setContent(pv)
                p.appearance = Theme.appearance(for: def.style)
                p.host.setStyle(def.style)
                if p.frame != frame { p.setFrame(frame, display: false) }
                if !p.isVisible {
                    p.alphaValue = 0
                    p.orderFrontRegardless()
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.22 * motionFactor
                        p.animator().alphaValue = 1
                    }
                }
            }
        }
        for (id, p) in peeks where !used.contains(id) {
            p.orderOut(nil)
            p.host.releaseContent()
            peeks[id] = nil
        }
    }

    private func removePeeks() {
        for p in peeks.values { p.orderOut(nil); p.host.releaseContent() }
        if !peeks.isEmpty { DockHoverBubble.shared.hide() }
        peeks.removeAll()
    }

    private func peekClicked(_ id: UUID) {
        guard let p = peeks[id], let c = view.cell(for: id), let w = c.widget, let s = screen else { return }
        DockHoverBubble.shared.hide()
        w.click(anchor: p.frame, edge: def.edge, screen: s)
    }

    private func peekHovered(_ id: UUID, _ inside: Bool) {
        guard inside, let p = peeks[id], let c = view.cell(for: id) else { DockHoverBubble.shared.hide(); return }
        DockHoverBubble.shared.show(c.displayName, anchor: p.frame, edge: def.edge, appearance: Theme.appearance)
    }

    /// A widget's label / badge / peek view changed.
    func widgetChanged() {
        if visibility == .hidden { updatePeeks() }
    }

    /// NSWorkspace launch / quit / activation: running dots and the open-apps section.
    func runningAppsChanged() {
        guard isShown else { return }   // refreshed on the next reveal
        view.updateRunning()
        if view.refreshRunningApps() { relayout(animated: true) }
    }

    /// Bring the visible state in line with the real pointer position and settings.
    func reconcile() {
        guard !suppressed, let g = geometry else { return }
        switch visibility {
        case .shown:
            if !autoHideActive { cancelHide(); removeMonitors(); sticky = false; return }
            installMonitors()
            evaluateMouse()
        case .hidden:
            if !autoHideActive { reveal(); return }
            showTriggerIfNeeded()
            if g.triggerFrame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) {
                scheduleReveal(delay: g.triggerUsesWatcher ? watchDelay : nil)
            }
        case .showing, .hiding:
            break // the animation's completion reconciles
        }
    }

    /// After wake / screen changes: drop any half-finished animation and pick the correct state.
    func resetVisibility() {
        guard !suppressed, let g = geometry else { return }
        cancelHide(); cancelReveal()
        animGen += 1
        if !autoHideActive || (isShown && (sticky || isHeld || g.keepsOpen(NSEvent.mouseLocation))) {
            visibility = .shown
            view.slider.setFrameOrigin(.zero)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            trigger.orderOut(nil)
            if autoHideActive { installMonitors() } else { removeMonitors() }
        } else {
            enterHidden()
        }
        reconcile()
    }

    // MARK: Pointer

    private func evaluateMouse() {
        if visibility == .hiding, reversibleHide, let g = geometry, g.keepsOpen(NSEvent.mouseLocation) {
            reveal()   // pointer came back while the dock was sliding away
            return
        }
        guard autoHideActive, isShown, let g = geometry else { return }
        if g.keepsOpen(NSEvent.mouseLocation) {
            visitedSinceReveal = true
            cancelHide()
            return
        }
        if sticky && !visitedSinceReveal { return }
        if hideWork == nil { scheduleHide() }
    }

    private func scheduleHide() {
        cancelHide()
        let w = DispatchWorkItem { [weak self] in
            self?.hideWork = nil
            self?.hideTimerFired()
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, hideDelay), execute: w)
    }

    private func hideTimerFired() {
        guard autoHideActive, isShown, let g = geometry else { return }
        if g.keepsOpen(NSEvent.mouseLocation) { return }
        if isHeld { return }                       // the next pointer move or hold release re-evaluates
        if sticky && !visitedSinceReveal { return }
        hide()
        reversibleHide = visibility == .hiding
    }

    private func cancelHide() { hideWork?.cancel(); hideWork = nil }

    private func scheduleReveal(delay: Double? = nil) {
        guard revealWork == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.revealWork = nil
            guard let g = self.geometry, self.visibility == .hidden || self.visibility == .hiding else { return }
            // Still at the edge (or dragging over it)?
            if g.triggerFrame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) { self.reveal() }
        }
        revealWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay ?? revealDelay), execute: w)
    }

    private func cancelReveal() { revealWork?.cancel(); revealWork = nil }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseUp]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.evaluateMouse() }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.evaluateMouse(); return e }) {
            monitors.append(l)
        }
    }

    private func removeMonitors() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
    }

    // Edge trigger callbacks
    func edgeEntered() {
        guard autoHideActive, !suppressed else { return }
        scheduleReveal()
    }
    func edgeExited() { cancelReveal() }
    func edgeDragEntered() {
        guard autoHideActive, !suppressed else { return }
        scheduleReveal()
    }

    // Dock view callbacks
    func mouseInDock(_ inside: Bool) {
        if inside { visitedSinceReveal = true; cancelHide() } else { evaluateMouse() }
    }

    /// A dock item is being dragged somewhere (see `DockManager.dragMoved`).
    func dragMoved() {
        if visibility == .hidden { edgeWatchMoved() } else { evaluateMouse() }
    }

    func hold(_ on: Bool) {
        localHolds = max(0, localHolds + (on ? 1 : -1))
        if on { cancelHide() } else { DispatchQueue.main.async { [weak self] in self?.reconcile() } }
    }

    // MARK: Keyboard (dock opened with the hot key)

    private(set) var keyboardActive = false

    func beginKeyboard() {
        guard isShown, !keyboardActive else { return }
        keyboardActive = true
        panel.allowsKey = true
        panel.makeKey()
        panel.makeFirstResponder(view)
        let items = view.cells.indices.filter { !view.cells[$0].isDivider }
        view.setKeyIndex(items.dropFirst().first ?? items.first)   // cell 0 is the search glyph
        keepRevealed()
    }

    func endKeyboard(returnFocus: Bool = true) {
        guard keyboardActive else { return }
        keyboardActive = false
        view.setKeyIndex(nil)
        panel.allowsKey = false
        // Rıhtım isn't the active app; a key panel hands the keys back when it leaves the screen.
        if returnFocus, panel.isKeyWindow { panel.orderOut(nil); panel.orderFrontRegardless() }
    }

    /// Another window took the keys: a click elsewhere, a panel opened from here, or Tab to another dock.
    private func keyboardLost() {
        guard keyboardActive else { return }
        endKeyboard(returnFocus: false)
        if !DockManager.shared.controllers.values.contains(where: { $0.keyboardActive }) { sticky = false }
        DispatchQueue.main.async { [weak self] in self?.reconcile() }
    }

    /// Restarts the hot-key timeout of a dock that is on screen because of the hot key.
    func keepRevealed() {
        guard sticky || keyboardActive, isShown else { return }
        sticky = autoHideActive
        visitedSinceReveal = false
        cancelHide()
        scheduleStickyTimeout()
    }

    /// Returns false when the key isn't used by the dock.
    func keyPressed(_ e: NSEvent) -> Bool {
        guard keyboardActive, let a = DockKeys.action(keyCode: e.keyCode, characters: e.charactersIgnoringModifiers ?? "",
                                                      flags: e.modifierFlags, vertical: def.edge.isVertical) else { return false }
        DockManager.shared.keyboardUsed()
        let selectable = view.cells.map { !$0.isDivider }
        switch a {
        case .step(let d): view.setKeyIndex(DockKeys.step(selectable, from: view.keyIndex, by: d))
        case .jump(let t):
            if let i = DockKeys.jump(view.cells.map(\.displayName), selectable, from: view.keyIndex, to: t) { view.setKeyIndex(i) }
        case .switchDock(let d): DockManager.shared.switchKeyboard(from: self, by: d)
        case .undo: DockUndo.shared.undo()
        case .close: DockManager.shared.closeKeyboard()
        case .remove:
            if let i = view.keyIndex, let id = view.cells[i].itemID { remove(id); view.setKeyIndex(view.keyIndex) } else { NSSound.beep() }
        case .open: if let i = view.keyIndex { openWithKeyboard(view.cells[i]) }
        }
        return true
    }

    private func openWithKeyboard(_ cell: DockItemCell) {
        activate(cell)
        guard cell.exists else { return }
        switch cell.kind {
        case .item(.folder): if FolderPreviewController.shared.isOpen { FolderPreviewController.shared.takeKeyboard() }
        case .item(.shelf): if ShelfController.shared.isOpen { ShelfController.shared.takeKeyboard() }
        case .item(.app), .item(.file), .running: DockManager.shared.closeKeyboard()
        default: break   // search, groups and widget panels take the keys themselves
        }
    }

    // MARK: Toggle / debug

    func toggleReveal() {
        userHidden = false
        sticky = autoHideActive
        reveal()
        scheduleStickyTimeout()
    }

    /// settings.hotKeyAutoHideAfter: a hot-key reveal the pointer never visits hides again (0 = stays).
    private func scheduleStickyTimeout() {
        cancelSticky()
        guard sticky || keyboardActive, hotKeyAutoHideAfter > 0 else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stickyWork = nil
            if !self.autoHideActive { self.endKeyboard(); return }   // stays on screen, but gives the keys back
            guard self.sticky, !self.visitedSinceReveal, self.isShown else { return }
            self.sticky = false
            guard let g = self.geometry, !g.keepsOpen(NSEvent.mouseLocation), !self.isHeld else { return }
            self.hide()
        }
        stickyWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + hotKeyAutoHideAfter, execute: w)
    }

    private func cancelSticky() { stickyWork?.cancel(); stickyWork = nil }

    func toggleHide() {
        sticky = false
        if !def.autoHide { userHidden = true }
        hide()
    }

    #if DEV
    func debugState() -> String {
        let f = panel.frame, o = view.slider.frame.origin
        return "dock “\(def.name)” edge=\(def.edge.rawValue) vis=\(visibility) panelVisible=\(panel.isVisible) triggerVisible=\(trigger.isVisible) " +
            "suppressed=\(suppressed) autoHide=\(autoHideActive) sticky=\(sticky) holds=\(localHolds) panel=\(NSStringFromRect(f)) " +
            "slider=\(NSStringFromPoint(o)) trigger=\(NSStringFromRect(trigger.frame)) hot=\(geometry.map { NSStringFromRect($0.hotZone) } ?? "-") " +
            "monitors=\(monitors.count) edgeWatch=\(edgeWatch.count) watcherMode=\(geometry?.triggerUsesWatcher ?? false) " +
            "peeks=\(peeks.values.map { NSStringFromRect($0.frame) }) stickyTimer=\(stickyWork != nil) " +
            "overflow=\(geometry?.overflow ?? false) cells=\(view.cells.count)"
    }
    #endif

    // MARK: Fullscreen

    func updateFullscreen() {
        guard let s = screen, !screenMissing else { return }
        lastFullscreenCheck = Date()
        let fs = def.hideInFullscreen && DockScreens.frontmostIsFullscreen(on: s)
        guard fs != fullscreenSuppressed else { return }
        fullscreenSuppressed = fs
        NSLog("Rıhtım: dock “\(def.name)” \(fs ? "hidden for fullscreen" : "back after fullscreen")")
        if fs { installFullscreenWatch() } else { removeFullscreenWatch() }
        if fs {
            forceHidden()
        } else if autoHideActive {
            enterHidden()
            reconcile()
        } else {
            reveal()
        }
    }

    private func installFullscreenWatch() {
        guard fullscreenWatch.isEmpty else { return }
        let handler: () -> Void = { [weak self] in
            guard let self, self.fullscreenSuppressed, let g = self.geometry,
                  g.triggerFrame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation),
                  Date().timeIntervalSince(self.lastFullscreenCheck) > 0.5 else { return }
            self.updateFullscreen()
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in handler() }) { fullscreenWatch.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in handler(); return e }) { fullscreenWatch.append(l) }
    }

    private func removeFullscreenWatch() {
        for m in fullscreenWatch { NSEvent.removeMonitor(m) }
        fullscreenWatch.removeAll()
    }

    // MARK: Item actions

    func activate(_ cell: DockItemCell) {
        guard let s = screen else { return }
        switch cell.kind {
        case .search:
            SearchController.shared.show()
        case .item(.separator):
            break
        case .item(.shelf):
            if ShelfController.shared.isOpen {
                ShelfController.shared.close()
            } else {
                if FolderPreviewController.shared.isOpen { FolderPreviewController.shared.close() }
                ShelfController.shared.show(anchor: panelAnchor(cell), edge: def.edge, screen: s)
            }
        case .item(.folder):
            guard let item = cell.item else { return }
            guard cell.exists else { NSSound.beep(); return }
            let fp = FolderPreviewController.shared
            if fp.isOpen && fp.currentItemID == item.id {
                fp.close()
            } else {
                if ShelfController.shared.isOpen { ShelfController.shared.close() }
                DockManager.shared.dockFolderID = item.id
                fp.show(item: item, anchor: panelAnchor(cell), edge: def.edge, screen: s)
            }
        case .item(.app), .item(.file):
            guard let item = cell.item else { return }
            guard cell.exists else { NSSound.beep(); return }
            if FolderPreviewController.shared.isOpen { FolderPreviewController.shared.close() }
            cell.bounce()
            FileOps.open(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.view.updateRunning() }
        case .item(.widget):
            closePanels(except: nil)
            if let w = cell.widget { w.click(anchor: panelAnchor(cell), edge: def.edge, screen: s) }
            else { cell.bounce() }   // placeholder tile: the widget isn't available in this build
        case .item(.group):
            guard let item = cell.item else { return }
            closePanels(except: .group)
            GroupPanelController.shared.toggle(item: item, anchor: panelAnchor(cell), edge: def.edge, screen: s)
        case .item(.runningApps):
            break   // the section's divider
        case .running:
            guard let app = cell.runningApp else { return }
            closePanels(except: nil)
            if let u = app.bundleURL { FileOps.openApplication(u) }
            else { if app.isHidden { app.unhide() }; app.activate() }
        }
        DispatchQueue.main.async { [weak self] in self?.reconcile() }
    }

    /// Where panels opened from `cell` attach: the icon, plus its label on a top dock (the label sits
    /// between the icon and the panel there).
    private func panelAnchor(_ cell: DockItemCell) -> NSRect {
        let icon = view.iconRectOnScreen(cell)
        guard def.edge == .top, let w = view.window else { return icon }
        let f = w.convertToScreen(cell.convert(cell.bounds, to: nil))
        return NSRect(x: icon.minX, y: f.minY, width: icon.width, height: icon.maxY - f.minY)
    }

    private enum PanelKind { case group }

    private func closePanels(except keep: PanelKind?) {
        if FolderPreviewController.shared.isOpen { FolderPreviewController.shared.close() }
        if ShelfController.shared.isOpen { ShelfController.shared.close() }
        if keep != .group, GroupPanelController.shared.isOpen { GroupPanelController.shared.close() }
    }

    func showMenu(for cell: DockItemCell?, event: NSEvent, in v: NSView) {
        let menu = buildMenu(for: cell)
        hold(true)
        // Released when the menu closes, before its action runs: an action may open a dialog (Rename…,
        // Add Item…) that stays up for as long as the user likes, and the dock must not wait for it.
        var held = true
        let release = { [weak self] in if held { held = false; self?.hold(false) } }
        let token = NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: menu, queue: nil) { _ in release() }
        NSMenu.popUpContextMenu(menu, with: event, for: v)
        NotificationCenter.default.removeObserver(token)
        release()
    }

    func buildMenu(for cell: DockItemCell?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let cell, cell.kind == .running, let app = cell.runningApp {
            RunningApps.menuItems(for: app).forEach(menu.addItem)
            menu.addItem(.separator())
        } else if let cell, let item = cell.item {
            switch item.kind {
            case .separator:
                menu.addItem(DockMenuItem(L("Ayırıcıyı kaldır", "Remove Separator")) { [weak self] in self?.remove(item.id) })
            case .runningApps:
                menu.addItem(DockMenuItem(L("Açık uygulamaları kaldır", "Remove Open Apps")) { [weak self] in self?.remove(item.id) })
            case .widget:
                let extra = cell.widget?.menuItems() ?? []
                extra.forEach(menu.addItem)
                if !extra.isEmpty { menu.addItem(.separator()) }
                menu.addItem(DockMenuItem(L("Dock'tan kaldır", "Remove from Dock")) { [weak self] in self?.remove(item.id) })
            case .group:
                let any = (item.children ?? []).contains { $0.exists }
                menu.addItem(DockMenuItem(L("Aç", "Open")) { [weak self] in self?.activate(cell) })
                menu.addItem(DockMenuItem(L("Hepsini aç", "Open All"), enabled: any) { GroupPanelController.openAll(item) })
                menu.addItem(DockMenuItem(L("Adını değiştir…", "Rename…")) { [weak self] in self?.rename(item) })
                menu.addItem(.separator())
                menu.addItem(DockMenuItem(L("Dock'tan kaldır", "Remove from Dock")) { [weak self] in self?.remove(item.id) })
            case .shelf:
                menu.addItem(DockMenuItem(L("Aç", "Open")) { [weak self] in self?.activate(cell) })
                menu.addItem(.separator())
                menu.addItem(DockMenuItem(L("Dock'tan kaldır", "Remove from Dock")) { [weak self] in self?.remove(item.id) })
            default:
                if !cell.exists {
                    let warn = NSMenuItem(title: L("Bulunamadı: ", "Not found: ") + (item.url?.path ?? item.path), action: nil, keyEquivalent: "")
                    warn.isEnabled = false
                    warn.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                        .withSymbolConfiguration(.preferringMulticolor())
                    menu.addItem(warn)
                    menu.addItem(.separator())
                }
                menu.addItem(DockMenuItem(L("Aç", "Open"), enabled: cell.exists) { FileOps.open(item) })
                if DesktopTidy.isStored(item.url) {
                    let back = DockMenuItem(L("Masaüstüne geri koy", "Put Back on Desktop")) { [weak self] in
                        guard let self else { return }
                        DesktopTidy.remove(item, fromDock: self.def.id)
                    }
                    back.image = NSImage(systemSymbolName: "arrow.uturn.backward.circle", accessibilityDescription: nil)
                    back.toolTip = L("Dock'tan kaldırır ve masaüstüne taşır. Dock'tan masaüstüne sürükleyerek de yapabilirsin.",
                                     "Removes it from the dock and moves it back to the Desktop. You can also drag it from the dock to the Desktop.")
                    menu.addItem(back)
                }
                menu.addItem(DockMenuItem(L("Finder'da göster", "Show in Finder"), enabled: cell.exists) {
                    if let u = item.url { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                })
                let copyPath = DockMenuItem(L("Yolu kopyala", "Copy Path"), enabled: item.url != nil) {
                    if let u = item.url { FileOps.copyPaths([u]) }
                }
                copyPath.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
                menu.addItem(copyPath)
                menu.addItem(DockMenuItem(L("Adını değiştir…", "Rename…")) { [weak self] in self?.rename(item) })
                menu.addItem(.separator())
                if item.kind == .app, cell.running, let path = item.url?.standardizedFileURL.path,
                   let app = RunningApps.app(forBundlePath: path) {
                    RunningApps.menuItems(for: app).forEach(menu.addItem)
                    menu.addItem(.separator())
                }
                if DesktopTidy.isStored(item.url) {
                    let keep = DockMenuItem(L("Dock'tan kaldır (Rıhtım klasöründe kalsın)", "Remove from Dock (keep in Rıhtım folder)")) { [weak self] in
                        self?.remove(item.id)
                    }
                    keep.toolTip = DesktopTidy.storeURL.path
                    menu.addItem(keep)
                } else {
                    menu.addItem(DockMenuItem(L("Dock'tan kaldır", "Remove from Dock")) { [weak self] in self?.remove(item.id) })
                }
            }
            menu.addItem(.separator())
        } else {
            if cell?.kind == .search {
                menu.addItem(DockMenuItem(L("Ara…", "Search…")) { SearchController.shared.show() })
                menu.addItem(.separator())
            }
            menu.addItem(DockMenuItem(L("Öğe ekle…", "Add Item…")) { [weak self] in self?.addItemsWithPanel() })
            menu.addItem(DockMenuItem(L("Ayırıcı ekle", "Add Separator")) { [weak self] in
                guard let self else { return }
                ConfigStore.shared.updateDock(self.def.id) { $0.items.insert(DockItem(kind: .separator), at: DockController.tailIndex($0.items)) }
            })
            menu.addItem(DockMenuItem(L("Otomatik gizle", "Automatically Hide"), state: def.autoHide ? .on : .off) { [weak self] in
                guard let self else { return }
                ConfigStore.shared.updateDock(self.def.id) { $0.autoHide.toggle() }
            })
            menu.addItem(.separator())
        }
        if let title = DockUndo.shared.menuTitle { menu.addItem(DockMenuItem(title) { DockUndo.shared.undo() }) }
        let dockID = def.id
        menu.addItem(DockMenuItem(L("Dock ayarları…", "Dock Settings…")) { SettingsWindowController.shared.show(tab: .docks, selectDock: dockID) })
        return menu
    }

    /// Index before the trailing separator + shelf, where new items go.
    static func tailIndex(_ items: [DockItem]) -> Int {
        var i = items.count
        while i > 0, [.shelf, .separator].contains(items[i - 1].kind) { i -= 1 }
        return i
    }

    func remove(_ id: UUID) {
        DockManager.shared.removeItem(id)
    }

    private func rename(_ item: DockItem) {
        let original: String = {
            var copy = item
            copy.customName = nil
            return copy.displayName
        }()
        let alert = NSAlert()
        alert.messageText = L("Adını değiştir", "Rename")
        alert.informativeText = L("Dock'ta görünecek ad. Dosyanın kendisi yeniden adlandırılmaz.",
                                  "The name shown in the dock. The file itself is not renamed.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = item.displayName
        alert.accessoryView = field
        alert.addButton(withTitle: L("Kaydet", "Save"))
        alert.addButton(withTitle: L("Vazgeç", "Cancel"))
        if item.customName != nil { alert.addButton(withTitle: L("Özgün ada dön", "Use Original Name")) }
        alert.window.initialFirstResponder = field
        NSApp.activate()
        let r = alert.runModal()
        let id = item.id
        switch r {
        case .alertFirstButtonReturn:
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            ConfigStore.shared.updateDock(def.id) { d in
                if let i = d.items.firstIndex(where: { $0.id == id }) {
                    d.items[i].customName = (name.isEmpty || name == original) ? nil : name
                }
            }
        case .alertThirdButtonReturn:
            ConfigStore.shared.updateDock(def.id) { d in
                if let i = d.items.firstIndex(where: { $0.id == id }) { d.items[i].customName = nil }
            }
        default: break
        }
    }

    private func addItemsWithPanel() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        p.treatsFilePackagesAsDirectories = false
        p.prompt = L("Dock'a ekle", "Add to Dock")
        NSApp.activate()
        guard p.runModal() == .OK else { return }
        _ = insert(p.urls, at: DockController.tailIndex(def.items))
    }

    /// New items (folder / app / file by type) at `index`. Paths already in the dock move instead of duplicating.
    @discardableResult
    func insert(_ urls: [URL], at index: Int) -> Bool {
        // The dock can go away while "Add Item…" is open (profile switch): don't move files for nothing.
        guard !urls.isEmpty, ConfigStore.shared.settings.docks.contains(where: { $0.id == def.id }) else { return false }
        let urls = DesktopTidy.adopt(urls)   // Desktop items move into ~/Rıhtım
        ConfigStore.shared.updateDock(def.id) { d in
            var idx = min(max(0, index), d.items.count)
            for u in urls {
                let p = u.standardizedFileURL.path
                if let existing = d.items.firstIndex(where: { $0.kind != .shelf && $0.kind != .separator && ($0.path == p || $0.url?.standardizedFileURL.path == p) }) {
                    let it = d.items.remove(at: existing)
                    if existing < idx { idx -= 1 }
                    d.items.insert(it, at: idx)
                } else {
                    d.items.insert(DockItem(kind: DockItemKinds.kind(for: u), url: u), at: idx)
                }
                idx += 1
            }
        }
        return true
    }

    func moveItem(_ id: UUID, toIndex index: Int) -> Bool {
        DockManager.shared.moveItem(id, toDock: def.id, index: index)
    }

    func drop(_ urls: [URL], onto item: DockItem, copy: Bool) -> Bool {
        switch item.kind {
        case .folder:
            guard let u = item.url else { return false }
            return FileOps.drop(urls, onto: u, copy: copy)
        case .shelf:
            ShelfController.shared.add(urls)
            view.updateBadges()
            return true
        case .app:
            guard let app = item.url else { return false }
            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            return true
        default:
            return false
        }
    }
}
