import AppKit

/// Rules for dragging an item out of a dock. Pure, tested by DockSelfTest.
enum DockDragRules {
    /// An area where letting go keeps the item: within `margin` points of `rect`.
    struct Zone { var rect: NSRect; var margin: CGFloat }

    /// How far from a dock's background counts as "clearly away". Always beyond the dock's own panel
    /// (which reaches out by up to 0.7 icon for magnification), so a drop can't be both accepted and "away".
    static func awayDistance(icon: CGFloat) -> CGFloat { max(80, icon * 1.5) }

    static func isAway(_ p: NSPoint, from zones: [Zone]) -> Bool {
        !zones.contains { z in
            let dx = max(z.rect.minX - p.x, 0, p.x - z.rect.maxX)
            let dy = max(z.rect.minY - p.y, 0, p.y - z.rect.maxY)
            return hypot(dx, dy) <= z.margin
        }
    }

    /// `accepted`: some drop target took it. `stored`: the file lives in ~/Sidepier and belongs to the item.
    static func removes(accepted: Bool, away: Bool, stored: Bool, cancelled: Bool) -> Bool {
        away && !accepted && !stored && !cancelled
    }

    /// Scroll speed (-1…1) for a drag at `pos` along a scrolling dock of `length`: only near the ends.
    static func autoScroll(at pos: CGFloat, length: CGFloat, zone: CGFloat) -> CGFloat {
        guard zone > 0, length > 2 * zone else { return 0 }
        if pos < zone { return -min(1, (zone - pos) / zone) }
        if pos > length - zone { return min(1, (pos - (length - zone)) / zone) }
        return 0
    }
}

/// The running drag of a dock item or of an item in a group panel. Other apps only ever see a private
/// pasteboard type, except for items that live in ~/Sidepier: Finder may move those (e.g. to the Desktop).
final class DockDragOut {
    private(set) static var current: DockDragOut?

    let id: UUID
    private let image: NSImage
    /// The file in ~/Sidepier, nil for everything else.
    private let storedPath: String?
    private(set) var away = false

    private init(item: DockItem, image: NSImage) {
        id = item.id
        self.image = image
        storedPath = item.url.flatMap { DesktopTidy.isStored($0) && FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil }
    }

    var pasteboardItem: NSPasteboardItem {
        let pb = NSPasteboardItem()
        pb.setString(id.uuidString, forType: .rihtimDockItem)
        if let storedPath { pb.setString(URL(fileURLWithPath: storedPath).absoluteString, forType: .fileURL) }
        return pb
    }

    @discardableResult
    static func prepare(item: DockItem, image: NSImage) -> DockDragOut {
        let d = DockDragOut(item: item, image: image)
        current = d
        return d
    }

    /// `frame` is in `view`'s coordinates.
    static func begin<V: NSView & NSDraggingSource>(item: DockItem, image: NSImage, frame: NSRect, from view: V, event: NSEvent) {
        let di = NSDraggingItem(pasteboardWriter: prepare(item: item, image: image).pasteboardItem)
        di.setDraggingFrame(frame, contents: image)
        let session = view.beginDraggingSession(with: [di], event: event, source: view)
        session.draggingFormation = .none
    }

    func operationMask(_ context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication || storedPath != nil ? .move : []
    }

    func moved(to p: NSPoint) {
        away = storedPath == nil && DockDragRules.isAway(p, from: DockManager.shared.keepZones())
        if away {
            let s = image.size
            DockHoverBubble.shared.show(L("Kaldır", "Remove"), anchor: NSRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height),
                                        edge: .bottom, appearance: Theme.appearance)
        } else {
            DockHoverBubble.shared.hide()
        }
        DockManager.shared.dragMoved()
    }

    /// Esc ends a drag while the button is still down.
    static var cancelledByKey: Bool {
        NSEvent.pressedMouseButtons & 1 != 0 || CGEventSource.keyState(.combinedSessionState, key: 53)
    }

    /// Removes the item if it was let go away from every dock. Returns whether it did (then nothing snaps back).
    func ended(at p: NSPoint, operation: NSDragOperation, cancelled: Bool) -> Bool {
        moved(to: p)
        DockDragOut.current = nil
        DockHoverBubble.shared.hide()
        if let storedPath, !operation.isEmpty { followMovedFile(storedPath) }
        guard DockDragRules.removes(accepted: !operation.isEmpty, away: away, stored: storedPath != nil, cancelled: cancelled),
              DockManager.shared.removeItem(id) else { return false }
        DockPoof.show(image, at: p)
        return true
    }

    /// Finder moved the file out of ~/Sidepier → drop the dock item. Checked twice in case Finder is slow.
    /// Not undoable: the file is somewhere else now.
    private func followMovedFile(_ path: String) {
        for delay in [0.4, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [id] in
                guard !FileManager.default.fileExists(atPath: path) else { return }
                DockManager.shared.removeItem(id, undoable: false)
            }
        }
    }
}

/// The removed icon fading away where it was let go.
enum DockPoof {
    static func show(_ image: NSImage, at p: NSPoint) {
        let s = image.size, side = max(s.width, s.height) * 1.5
        guard side > 0 else { return }
        let w = NSPanel(contentRect: NSRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.level = .popUpMenu
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let v = NSView()
        v.wantsLayer = true
        w.contentView = v
        let icon = CALayer()
        icon.frame = CGRect(x: (side - s.width) / 2, y: (side - s.height) / 2, width: s.width, height: s.height)
        icon.contents = image
        icon.opacity = 0
        v.layer?.addSublayer(icon)
        w.orderFrontRegardless()

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = 1.4
        let g = CAAnimationGroup()
        g.animations = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? [fade] : [fade, grow]
        g.duration = 0.25
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { w.orderOut(nil) }
        icon.add(g, forKey: "poof")
        CATransaction.commit()
    }
}
