import AppKit

/// "Geri al" after an item was removed from a dock. Session only; the newest removal is undone first.
/// Removing never touches the file, so putting the same item back is all there is to do.
final class DockUndo {
    static let shared = DockUndo()

    struct Entry {
        var place: DockItemPlace
        /// The dock's (or group's) items right after the removal: unchanged = the old index is still right.
        var rest: [UUID]
    }

    private var entries: [Entry] = []

    /// Call right before or right after removing `item` from `dockID`'s items (`index` = where it was).
    /// Shows the "Geri al" bubble.
    func recordRemoval(item: DockItem, dockID: UUID, index: Int) {
        record(DockItemPlace(item: item, dockID: dockID, groupID: nil, index: index))
    }

    func record(_ place: DockItemPlace) {
        guard let list = ConfigStore.shared.settings.siblings(of: place) else { return }
        entries.removeAll { $0.place.item.id == place.item.id }
        entries.append(Entry(place: place, rest: list.map(\.id).filter { $0 != place.item.id }))
        if entries.count > 20 { entries.removeFirst() }
        let name = DockUndo.name(place.item)
        DockNotice.shared.show(L("“\(name)” kaldırıldı", "“\(name)” removed"),
                               action: (L("Geri al", "Undo"), { [weak self] in self?.undo(place.item.id) }),
                               dock: place.dockID, seconds: 6)
    }

    static func name(_ item: DockItem) -> String {
        item.kind == .separator ? L("Ayırıcı", "Separator") : item.displayName
    }

    /// Newest removal that can still be undone.
    private var current: Entry? {
        let s = ConfigStore.shared.settings
        return entries.last { DockUndo.canRestore($0.place, in: s) }
    }

    /// Context menu title, nil when there is nothing to undo.
    var menuTitle: String? {
        current.map { let n = DockUndo.name($0.place.item); return L("Geri al: “\(n)”", "Undo: “\(n)”") }
    }

    /// Undoes the removal of `id`, or the newest one.
    func undo(_ id: UUID? = nil) {
        let s = ConfigStore.shared.settings
        let e = id == nil ? current : entries.first { $0.place.item.id == id && DockUndo.canRestore($0.place, in: s) }
        guard let e else { return }
        entries.removeAll { $0.place.item.id == e.place.item.id }
        DockNotice.shared.hide()
        ConfigStore.shared.update { DockUndo.restore(e, in: &$0) }
    }

    /// False when the dock is gone (other profile), the item is back already, a dock would get a second
    /// shelf, or the file has left ~/Sidepier since (then the item no longer stands for the same thing).
    static func canRestore(_ p: DockItemPlace, in s: AppSettings) -> Bool {
        guard let list = s.siblings(of: p), s.place(of: p.item.id) == nil else { return false }
        if p.item.kind == .shelf, list.contains(where: { $0.kind == .shelf }) { return false }
        if !p.item.path.isEmpty, DesktopTidy.isStorePath(p.item.path) {
            return p.item.exists && DesktopTidy.isStored(p.item.url)   // also after a rename in the Finder
        }
        return true
    }

    static func restore(_ e: Entry, in s: inout AppSettings) {
        guard var list = s.siblings(of: e.place) else { return }
        let same = list.map(\.id) == e.rest
        list.insert(e.place.item, at: same ? min(e.place.index, list.count) : list.count)
        s.setSiblings(of: e.place, list)
    }
}

/// Small bubble next to a dock (or low on the main screen) that never takes the keyboard.
final class DockNotice {
    static let shared = DockNotice()

    private let panel = RihtimPanel(size: NSSize(width: 200, height: 40))
    private let label = NSTextField(labelWithString: "")
    private let button = NoticeButton(title: "", target: nil, action: nil)
    private var handler: (() -> Void)?
    private var hideWork: DispatchWorkItem?

    var isVisible: Bool { hideWork != nil }
    var frame: NSRect { panel.frame }
    var text: String { label.stringValue }

    private init() {
        panel.allowsKey = false
        let root = panel.installThemedBackground()
        label.font = .systemFont(ofSize: 13)
        label.textColor = Theme.labelColor
        label.lineBreakMode = .byTruncatingMiddle
        button.isBordered = false
        button.font = .systemFont(ofSize: 13, weight: .semibold)
        button.contentTintColor = .controlAccentColor
        button.target = self
        button.action = #selector(press)
        root.addSubview(label)
        root.addSubview(button)
    }

    /// `dock` nil (or without a place on screen): centred low on the main screen.
    func show(_ text: String, action: (title: String, run: () -> Void)? = nil, dock: UUID? = nil, seconds: Double) {
        label.stringValue = text
        handler = action?.run
        button.title = action?.title ?? ""
        button.isHidden = action == nil

        let ls = label.intrinsicContentSize
        let lw = min(ceil(ls.width) + 8, 300), h: CGFloat = 36, pad: CGFloat = 14
        let bw = action == nil ? 0 : ceil(button.intrinsicContentSize.width) + 12
        let size = NSSize(width: pad + lw + (action == nil ? pad : 6 + bw + 4), height: h)
        label.frame = NSRect(x: pad, y: (h - ceil(ls.height)) / 2, width: lw, height: ceil(ls.height))
        button.frame = NSRect(x: pad + lw + 6, y: 4, width: bw, height: h - 8)

        let c = dock.flatMap { DockManager.shared.controllers[$0] }
        if let c, c.isAvailable, let g = c.geometry, let s = c.screen {
            panel.setFrame(PanelPlacement.frame(size: size, anchor: g.bgFrame, edge: c.def.edge, screen: s), display: true)
        } else if let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.18, width: size.width, height: h).integral, display: true)
        }
        panel.contentView?.frame = NSRect(origin: .zero, size: panel.frame.size)
        panel.animateIn(from: c?.def.edge)
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        scheduleHide(seconds)
    }

    func hide() {
        guard hideWork != nil else { return }
        hideWork?.cancel()
        hideWork = nil
        handler = nil
        panel.animateOut {}
    }

    private func scheduleHide(_ seconds: Double) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // About to press the button: wait until the pointer has left.
            if self.handler != nil, self.panel.frame.contains(NSEvent.mouseLocation) { self.scheduleHide(1) } else { self.hide() }
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    @objc private func press() {
        let run = handler
        hide()
        run?()
    }

    /// Self-test: a click on the button, delivered to our own window only.
    func debugClick() {
        let p = NSPoint(x: button.frame.midX, y: button.frame.midY)
        for t in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
            guard let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            // The button tracks the mouse in its own loop: the "up" has to be waiting in the queue already.
            if t == .leftMouseUp { NSApp.postEvent(e, atStart: false) } else { panel.sendEvent(e) }
        }
    }
}

private final class NoticeButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
