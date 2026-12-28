import AppKit

/// Creates one controller per enabled DockDef, rebuilds on
/// `.rihtimSettingsChanged`, handles screens / sleep / fullscreen, global hot keys.
final class DockManager {
    static let shared = DockManager()

    private(set) var controllers: [UUID: DockController] = [:]
    /// --show-dock / debug: never auto-hide.
    private(set) var debugPinned = false
    private var holdCount = 0
    private var started = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var screenFollowUp: DispatchWorkItem?
    private var fullscreenFollowUp: DispatchWorkItem?
    private var visibilityCheckPending = false
    private var appsWork: DispatchWorkItem?
    /// Folder item whose grid was opened from a dock (the grid can also be opened without one).
    var dockFolderID: UUID?
    private var shownProfile: UUID?

    /// Stage Manager is on (its strip lives on the left edge; the UI warns when a left dock is on).
    /// Read-only look at com.apple.WindowManager, never written.
    var stageManagerOn: Bool {
        UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") ?? false
    }

    /// Something outside the dock (folder grid, shelf, search…) wants docks to stay put.
    var isHeldGlobally: Bool {
        holdCount > 0 || FolderPreviewController.shared.isOpen || ShelfController.shared.isOpen
    }

    func start() {
        guard !started else { return }
        started = true
        FolderPreviewController.shared.onClose = { [weak self] in self?.holdsChanged() }

        let nc = NotificationCenter.default
        let ws = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ block: @escaping () -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in block() }))
        }
        on(nc, .rihtimSettingsChanged) { [weak self] in self?.syncDocks() }
        on(nc, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.screensChanged() }
        on(ws, NSWorkspace.didWakeNotification) { [weak self] in self?.wake() }
        on(ws, NSWorkspace.screensDidWakeNotification) { [weak self] in self?.wake() }
        on(ws, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in self?.spaceChanged() }
        on(ws, NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.checkFullscreen(); self?.appsChanged() }
        on(ws, NSWorkspace.didLaunchApplicationNotification) { [weak self] in self?.appsChanged() }
        on(ws, NSWorkspace.didTerminateApplicationNotification) { [weak self] in self?.appsChanged() }

        shownProfile = ConfigStore.shared.settings.activeProfileID
        syncDocks()
        checkFullscreen()
        #if DEV
        DockDebug.installIfNeeded()
        #endif
    }

    // MARK: Docks

    func syncDocks() {
        let s = ConfigStore.shared.settings
        let wanted = s.docks.filter(\.enabled)
        let wantedIDs = Set(wanted.map(\.id))
        closePanelsOfMissingItems(s)
        for (id, c) in controllers where !wantedIDs.contains(id) {
            c.teardown()
            controllers[id] = nil
        }
        for def in wanted {
            if let c = controllers[def.id] {
                c.update(def: def, settings: s)
            } else {
                let c = DockController(def: def, settings: s)
                controllers[def.id] = c
                c.updateFullscreen()
            }
        }
        DockHotKeys.shared.apply(toggle: s.toggleHotKey, search: s.searchHotKey, profile: s.profileHotKey)
        dockVisibilityChanged()
        if s.activeProfileID != shownProfile {
            // The first profile is created around the docks already on screen: nothing to announce.
            if shownProfile != nil, let p = s.profiles.first(where: { $0.id == s.activeProfileID }) {
                DockNotice.shared.show(p.name, seconds: 1.4)
            }
            shownProfile = s.activeProfileID
        }
    }

    /// Profile switch, dock turned off, item removed: a panel opened from an item that is gone closes.
    private func closePanelsOfMissingItems(_ s: AppSettings) {
        let items = s.docks.filter(\.enabled).flatMap(\.items)
        let folder = FolderPreviewController.shared
        if let id = folder.currentItemID, dockFolderID == id, !items.contains(where: { $0.id == id }) { folder.close() }
        if ShelfController.shared.isOpen, !items.contains(where: { $0.kind == .shelf }) { ShelfController.shared.close() }
        GroupPanelController.shared.sync(items)
    }

    // MARK: Badges

    /// A dock was shown or hidden: badges poll only while some dock is on screen.
    func dockVisibilityChanged() {
        guard !visibilityCheckPending else { return }
        visibilityCheckPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.visibilityCheckPending = false
            let on = ConfigStore.shared.settings.showBadges && self.controllers.values.contains { $0.isShown }
            DockBadgeMonitor.shared.setActive(on)
            if !ConfigStore.shared.settings.showBadges, !DockBadgeMonitor.shared.current.isEmpty { DockBadgeMonitor.shared.clear() }
        }
    }

    /// Bundle ids of running apps in docks that are on screen.
    func badgeCandidates() -> [String] {
        controllers.values.filter(\.isShown).flatMap { $0.view.badgeBundleIDs() }
    }

    func applyBadges(_ labels: [String: String]) {
        for c in controllers.values { c.view.applyAppBadges(c.badgesEnabled ? labels : [:]) }
    }

    /// Moves an item (possibly between docks) to `index` of `dockID`'s items (index counted without the item).
    @discardableResult
    func moveItem(_ id: UUID, toDock dockID: UUID, index: Int) -> Bool {
        var ok = false
        ConfigStore.shared.update { ok = $0.moveItem(id, toDock: dockID, index: index) }
        return ok
    }

    /// Takes an item out of its dock or group and offers "Geri al". The file itself is never touched.
    @discardableResult
    func removeItem(_ id: UUID, undoable: Bool = true) -> Bool {
        guard let place = ConfigStore.shared.settings.place(of: id) else { return false }
        ConfigStore.shared.update { $0.removeItem(id) }
        if undoable { DockUndo.shared.record(place) }
        return true
    }

    // MARK: Dragging an item

    /// Where letting go of a dragged item keeps it: around the docks on screen, at the edge of hidden
    /// ones (about to slide in) and around an open group panel.
    func keepZones() -> [DockDragRules.Zone] {
        var out: [DockDragRules.Zone] = controllers.values.filter(\.isAvailable).compactMap { c in
            guard let g = c.geometry else { return nil }
            return c.isShown ? .init(rect: g.bgFrame, margin: DockDragRules.awayDistance(icon: g.metrics.icon))
                : .init(rect: g.triggerFrame, margin: 8)
        }
        if let f = GroupPanelController.shared.openFrame { out.append(.init(rect: f, margin: 24)) }
        return out
    }

    /// No mouse-move events arrive during a drag: hidden docks are told so their edge can reveal them.
    func dragMoved() {
        for c in controllers.values { c.dragMoved() }
    }

    // MARK: System events

    func screensChanged() {
        for c in controllers.values { c.screensChanged() }
        // Displays often report in several steps; settle once more shortly after.
        followUpScreens(after: 0.8)
    }

    func wake() {
        for c in controllers.values { c.screensChanged() }
        followUpScreens(after: 1.5)
    }

    private func followUpScreens(after delay: Double) {
        screenFollowUp?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            for c in self.controllers.values { c.relayout(); c.resetVisibility(); c.updateFullscreen() }
        }
        screenFollowUp = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func spaceChanged() {
        for c in controllers.values where c.isShown { c.panel.orderFrontRegardless() }
        checkFullscreen()
    }

    func checkFullscreen() {
        for c in controllers.values { c.updateFullscreen() }
        // Fullscreen transitions animate (exiting can take longer than a second); look again once
        // they have settled.
        fullscreenFollowUp?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.controllers.values.forEach { $0.updateFullscreen() } }
        fullscreenFollowUp = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self, weak w] in
            guard let w, !w.isCancelled else { return }
            self?.controllers.values.forEach { $0.updateFullscreen() }
        }
    }

    /// Launch / quit / activation: coalesced (several notifications often arrive together).
    private func appsChanged() {
        appsWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.controllers.values.forEach { $0.runningAppsChanged() } }
        appsWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    // MARK: Public API

    /// ⌥⌘D: slide every dock in (or out if all are visible). `keyboard`: the first dock takes the keys.
    func toggleAll(keyboard: Bool = false) {
        let available = controllers.values.filter(\.isAvailable)
        if available.contains(where: { !$0.isShown }) {
            available.forEach { $0.toggleReveal() }
            if keyboard { shownInOrder.first?.beginKeyboard() }
        } else {
            available.forEach { $0.toggleHide() }
        }
    }

    // MARK: Keyboard

    private var shownInOrder: [DockController] {
        ConfigStore.shared.settings.docks.compactMap { controllers[$0.id] }.filter { $0.isShown && $0.isAvailable }
    }

    func switchKeyboard(from c: DockController, by delta: Int) {
        let list = shownInOrder
        guard list.count > 1, let i = list.firstIndex(where: { $0 === c }) else { return }
        list[(i + delta + list.count) % list.count].beginKeyboard()
    }

    /// A key was used: docks opened together stay a while longer.
    func keyboardUsed() { controllers.values.forEach { $0.keepRevealed() } }

    /// Esc, or something was opened: auto-hide docks slide out, the app in front gets the keys back.
    func closeKeyboard() {
        for c in shownInOrder {
            c.endKeyboard()
            if c.autoHideActive { c.hide() }
        }
    }

    #if DEV
    /// Keep docks visible (debug / screenshots).
    func pinVisibleForDebug() {
        debugPinned = true
        for c in controllers.values { c.reveal(animated: false); c.reconcile() }
    }

    func unpinForDebug() {
        debugPinned = false
        for c in controllers.values { c.reconcile() }
    }
    #endif

    /// Called by FolderPreview/Search/Shelf while their panel is open so the dock stays put.
    func holdOpen(_ hold: Bool) {
        holdCount = max(0, holdCount + (hold ? 1 : -1))
        holdsChanged()
    }

    private func holdsChanged() {
        // Let the caller finish closing (isOpen flips) before re-checking.
        DispatchQueue.main.async { [weak self] in self?.controllers.values.forEach { $0.reconcile() } }
    }

    #if DEV
    func debugReport() -> String {
        let lines = controllers.values.sorted { $0.def.name < $1.def.name }.map { $0.debugState() }
        return "Rıhtım dock state: pinned=\(debugPinned) holds=\(holdCount) heldGlobally=\(isHeldGlobally) mouse=\(NSStringFromPoint(NSEvent.mouseLocation)) " +
            "stageManager=\(stageManagerOn) badgesPolling=\(DockBadgeMonitor.shared.isActive) badgePolls=\(DockBadgeMonitor.shared.polls) " +
            "badges=\(DockBadgeMonitor.shared.current) \(GroupPanelController.shared.debugState)\n  " +
            lines.joined(separator: "\n  ")
    }
    #endif
}
