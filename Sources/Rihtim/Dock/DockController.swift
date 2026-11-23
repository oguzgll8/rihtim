import AppKit

/// One dock on one screen edge: panel + edge trigger + the auto-hide state machine.
///
/// Auto-hide rules (event driven, no polling):
/// - hidden: only the 2 pt trigger strip is on screen. Mouse rest (revealDelay) or a file drag reveals.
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

    /// Global settings that change how the dock is drawn.
    private struct GlobalKey: Equatable {
        var showLabels: Bool, magnification: Bool, background: BackgroundStyle, appearance: AppearanceMode, turkish: Bool
        init(_ s: AppSettings) {
            showLabels = s.showLabels; magnification = s.magnification
            background = s.background; appearance = s.appearance; turkish = Lang.isTurkish
        }
    }

    var suppressed: Bool { screenMissing || fullscreenSuppressed }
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
        view = DockView(metrics: DockController.metrics(def, s))
        trigger = EdgeTriggerWindow(edge: def.edge)
        trigger.controller = self
        view.controller = self
        panel.contentView = view
        panel.appearance = Theme.appearance
        panel.setBehavior(hideInFullscreen: def.hideInFullscreen)
        view.setItems(def.items, metrics: view.metrics)
        relayout()
        if !suppressed {
            if autoHideActive { enterHidden() } else { reveal() }
        }
    }

    static func metrics(_ d: DockDef, _ s: AppSettings) -> DockMetrics {
        DockMetrics(edge: d.edge, icon: CGFloat(max(24, min(128, d.iconSize))), labels: s.showLabels, magnify: s.magnification)
    }

    func teardown() {
        cancelReveal(); cancelHide(); removeMonitors()
        animGen += 1
        panel.orderOut(nil); trigger.orderOut(nil)
        panel.close(); trigger.close()
    }

    // MARK: Settings

    func update(def new: DockDef, settings s: AppSettings) {
        let old = def
        def = new
        revealDelay = s.revealDelay
        hideDelay = s.hideDelay
        let newKey = GlobalKey(s)
        let m = DockController.metrics(new, s)
        let keyChanged = newKey != globalKey
        globalKey = newKey

        let orderOnly = old.items != new.items && Set(old.items.map(\.id)) == Set(new.items.map(\.id)) && m == view.metrics
        if old.items != new.items || m != view.metrics || keyChanged {
            view.setItems(new.items, metrics: m)
        }
        view.updateBadges()
        if keyChanged {
            panel.appearance = Theme.appearance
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
        let g = DockGeometry.compute(metrics: view.metrics, kinds: view.cells.map(\.kind), screen: s, position: CGFloat(def.position))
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
        guard !suppressed, geometry != nil else { return }
        if isShown { cancelHide(); if autoHideActive { installMonitors() }; return }
        let from = visibility
        visibility = .showing
        visitedSinceReveal = false
        animGen += 1
        let gen = animGen
        view.refreshItemStates()
        trigger.orderOut(nil)
        if from == .hidden {
            view.slider.setFrameOrigin(reduceMotion ? .zero : view.hiddenOffset())
            panel.alphaValue = reduceMotion ? 0 : 1
        }
        panel.orderFrontRegardless()
        if autoHideActive { installMonitors() }
        let done = { [weak self] in
            guard let self, gen == self.animGen else { return }
            self.visibility = .shown
            self.view.slider.setFrameOrigin(.zero)
            self.panel.alphaValue = 1
            self.reconcile()
        }
        guard animated else { done(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduceMotion ? 0.2 : 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            if reduceMotion {
                view.slider.setFrameOrigin(.zero)
                panel.animator().alphaValue = 1
            } else {
                panel.alphaValue = 1
                view.slider.animator().setFrameOrigin(.zero)
            }
        }, completionHandler: done)
    }

    func hide(animated: Bool = true) {
        cancelHide(); cancelReveal()
        guard isShown else { return }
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
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduceMotion ? 0.2 : 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            ctx.allowsImplicitAnimation = true
            if reduceMotion {
                panel.animator().alphaValue = 0
            } else {
                view.slider.animator().setFrameOrigin(view.hiddenOffset())
            }
        }, completionHandler: done)
    }

    /// Settle in the hidden state immediately (no animation).
    private func enterHidden() {
        animGen += 1
        visibility = .hidden
        sticky = false
        panel.orderOut(nil)
        view.slider.setFrameOrigin(view.hiddenOffset())
        panel.alphaValue = 1
        removeMonitors()
        showTriggerIfNeeded()
    }

    /// Screen gone / fullscreen: nothing of this dock on screen.
    private func forceHidden() {
        cancelReveal(); cancelHide()
        enterHidden()
        trigger.orderOut(nil)
    }

    private func showTriggerIfNeeded() {
        if autoHideActive && !suppressed && visibility == .hidden {
            trigger.orderFrontRegardless()
        } else {
            trigger.orderOut(nil)
        }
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
            if g.triggerFrame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) { scheduleReveal() }
        case .showing, .hiding:
            break // the animation's completion reconciles
        }
    }

    /// After wake / screen changes: drop any half-finished animation and pick the correct state.
    func resetVisibility() {
        guard !suppressed, let g = geometry else { return }
        cancelHide(); cancelReveal()
        animGen += 1
        if !autoHideActive || (isShown && (sticky || g.hotZone.contains(NSEvent.mouseLocation))) {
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
        guard autoHideActive, isShown, let g = geometry else { return }
        if g.hotZone.contains(NSEvent.mouseLocation) {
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
        if g.hotZone.contains(NSEvent.mouseLocation) { return }
        if isHeld { return }                       // the next pointer move or hold release re-evaluates
        if sticky && !visitedSinceReveal { return }
        hide()
    }

    private func cancelHide() { hideWork?.cancel(); hideWork = nil }

    private func scheduleReveal() {
        guard revealWork == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.revealWork = nil
            guard let g = self.geometry, self.visibility == .hidden || self.visibility == .hiding else { return }
            // Still at the edge (or dragging over it)?
            if g.triggerFrame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) { self.reveal() }
        }
        revealWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, revealDelay), execute: w)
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

    func hold(_ on: Bool) {
        localHolds = max(0, localHolds + (on ? 1 : -1))
        if on { cancelHide() } else { DispatchQueue.main.async { [weak self] in self?.reconcile() } }
    }

    // MARK: Toggle / debug

    func toggleReveal() {
        userHidden = false
        sticky = autoHideActive
        reveal()
    }

    func toggleHide() {
        sticky = false
        if !def.autoHide { userHidden = true }
        hide()
    }

    func debugState() -> String {
        let f = panel.frame, o = view.slider.frame.origin
        return "dock “\(def.name)” edge=\(def.edge.rawValue) vis=\(visibility) panelVisible=\(panel.isVisible) triggerVisible=\(trigger.isVisible) " +
            "suppressed=\(suppressed) autoHide=\(autoHideActive) sticky=\(sticky) holds=\(localHolds) panel=\(NSStringFromRect(f)) " +
            "slider=\(NSStringFromPoint(o)) trigger=\(NSStringFromRect(trigger.frame)) hot=\(geometry.map { NSStringFromRect($0.hotZone) } ?? "-") " +
            "monitors=\(monitors.count) overflow=\(geometry?.overflow ?? false) cells=\(view.cells.count)"
    }

    // MARK: Fullscreen

    func updateFullscreen() {
        guard let s = screen, !screenMissing else { return }
        let fs = def.hideInFullscreen && DockScreens.frontmostIsFullscreen(on: s)
        guard fs != fullscreenSuppressed else { return }
        fullscreenSuppressed = fs
        if fs {
            forceHidden()
        } else if autoHideActive {
            enterHidden()
            reconcile()
        } else {
            reveal()
        }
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
                ShelfController.shared.show(anchor: view.iconRectOnScreen(cell), edge: def.edge, screen: s)
            }
        case .item(.folder):
            guard let item = cell.item else { return }
            guard cell.exists else { NSSound.beep(); return }
            let fp = FolderPreviewController.shared
            if fp.isOpen && fp.currentItemID == item.id {
                fp.close()
            } else {
                if ShelfController.shared.isOpen { ShelfController.shared.close() }
                fp.show(item: item, anchor: view.iconRectOnScreen(cell), edge: def.edge, screen: s)
            }
        case .item(.app), .item(.file):
            guard let item = cell.item else { return }
            guard cell.exists else { NSSound.beep(); return }
            if FolderPreviewController.shared.isOpen { FolderPreviewController.shared.close() }
            cell.bounce()
            FileOps.open(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.view.updateRunning() }
        case .item(.widget), .item(.group), .item(.runningApps):
            break   // TODO(Dock agent): widget click / group grid / running apps section
        }
        DispatchQueue.main.async { [weak self] in self?.reconcile() }
    }

    func showMenu(for cell: DockItemCell?, event: NSEvent, in v: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let cell, let item = cell.item {
            switch item.kind {
            case .separator:
                menu.addItem(DockMenuItem(L("Ayırıcıyı kaldır", "Remove Separator")) { [weak self] in self?.remove(item.id) })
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
                menu.addItem(DockMenuItem(L("Finder'da göster", "Show in Finder"), enabled: cell.exists) {
                    if let u = item.url { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                })
                menu.addItem(DockMenuItem(L("Adını değiştir…", "Rename…")) { [weak self] in self?.rename(item) })
                menu.addItem(.separator())
                if DesktopTidy.isStored(item.url) {
                    menu.addItem(DockMenuItem(L("Masaüstüne geri koy", "Put Back on Desktop")) { [weak self] in
                        guard let self else { return }
                        DesktopTidy.remove(item, fromDock: self.def.id)
                    })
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
        menu.addItem(DockMenuItem(L("Dock ayarları…", "Dock Settings…")) { SettingsWindowController.shared.show() })

        hold(true)
        NSMenu.popUpContextMenu(menu, with: event, for: v)
        hold(false)
    }

    /// Index before the trailing separator + shelf, where new items go.
    static func tailIndex(_ items: [DockItem]) -> Int {
        var i = items.count
        while i > 0, [.shelf, .separator].contains(items[i - 1].kind) { i -= 1 }
        return i
    }

    private func remove(_ id: UUID) {
        ConfigStore.shared.updateDock(def.id) { $0.items.removeAll { $0.id == id } }
    }

    private func rename(_ item: DockItem) {
        hold(true)
        defer { hold(false) }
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
        hold(true)
        defer { hold(false) }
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
        guard !urls.isEmpty else { return false }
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
