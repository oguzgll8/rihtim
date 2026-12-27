import AppKit

/// Content view of a dock panel: background, cells, magnification, scrolling,
/// mouse handling, drag & drop (drop target + reorder source).
final class DockView: NSView, NSDraggingSource {
    weak var controller: DockController?

    private(set) var metrics: DockMetrics
    private(set) var geometry: DockGeometry?
    private(set) var cells: [DockItemCell] = []
    private var position: CGFloat = 0.5

    /// Moves as a whole for the slide-in / slide-out animation.
    let slider = NSView()
    private let hitFill = NSView()
    private let bgShadow = NSView()
    private let bgContainer = NSView()
    private var bgView: NSView
    private let scrollView = NSScrollView()
    private let docView = DockDocView()
    private var overflow = false
    private let emptyHint = NSTextField(labelWithString: "")

    // Interaction state
    private var focus: CGFloat?
    private var hoverIndex: Int?
    private var pressIndex: Int?
    private var mouseDownPoint: NSPoint = .zero
    private var dragSourceIndex: Int?
    /// Item dragged out of the dock that lives in ~/Rıhtım: Finder may move it (e.g. onto the Desktop).
    private var dragOut: (id: UUID, path: String)?
    private var gapCell: Int?
    private var dropTargetIndex: Int?
    private var externalDragHold = false
    private var trackingArea: NSTrackingArea?

    /// settings.motionSpeed.factor (set by the controller).
    var motionFactor: CGFloat = 1
    private var items: [DockItem] = []
    /// PIDs shown in the open-apps section, in order.
    private var runningPIDs: [pid_t] = []
    private var widgetsActive = false

    init(metrics: DockMetrics) {
        self.metrics = metrics
        self.bgView = Theme.makeDockBackground()
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true

        hitFill.wantsLayer = true
        hitFill.layer?.backgroundColor = NSColor(white: 0.5, alpha: 0.012).cgColor
        addSubview(hitFill)

        slider.wantsLayer = true
        addSubview(slider)

        bgShadow.wantsLayer = true
        if let l = bgShadow.layer {
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = 0.22
            l.shadowRadius = 7
            l.shadowOffset = CGSize(width: 0, height: -1.5)
        }
        slider.addSubview(bgShadow)

        bgContainer.wantsLayer = true
        // Near-transparent fill keeps the gaps between icons clickable even with the "clear" style.
        bgContainer.layer?.backgroundColor = NSColor(white: 0.5, alpha: 0.012).cgColor
        bgContainer.layer?.cornerRadius = Theme.dockCornerRadius
        bgContainer.layer?.cornerCurve = .continuous
        slider.addSubview(bgContainer)
        installBackground()

        emptyHint.alignment = .center
        emptyHint.maximumNumberOfLines = 3
        emptyHint.font = .systemFont(ofSize: 11, weight: .medium)
        emptyHint.textColor = Theme.secondaryLabelColor
        emptyHint.isHidden = true
        slider.addSubview(emptyHint)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none
        scrollView.documentView = docView
        scrollView.contentView.drawsBackground = false
        scrollView.isHidden = true
        slider.addSubview(scrollView)

        registerForDraggedTypes([.fileURL, .rihtimDockItem])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    private func installBackground() {
        bgView.frame = bgContainer.bounds
        bgView.autoresizingMask = [.width, .height]
        bgContainer.addSubview(bgView)
    }

    /// Recreate the themed background (D's view follows settings live; this is a safety net).
    func refreshBackground() {
        bgView.removeFromSuperview()
        bgView = Theme.makeDockBackground()
        installBackground()
        bgContainer.layer?.cornerRadius = Theme.dockCornerRadius
    }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Every event inside the panel is ours (transparent areas are click-through at the window level).
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = superview.map { convert(point, from: $0) } ?? point
        return bounds.contains(p) ? self : nil
    }

    // MARK: Configuration

    func setItems(_ items: [DockItem], metrics newMetrics: DockMetrics) {
        let metricsChanged = newMetrics != metrics
        metrics = newMetrics
        self.items = items
        rebuildCells(running: runningSection(for: items))
        if metricsChanged { focus = nil }
    }

    var hasRunningSection: Bool { items.contains { $0.kind == .runningApps } }

    /// Apps for the open-apps section: running regular apps not already pinned as an app item here.
    private func runningSection(for items: [DockItem]) -> [NSRunningApplication] {
        guard items.contains(where: { $0.kind == .runningApps }) else { return [] }
        let pinned = Set(items.filter { $0.kind == .app }.compactMap { $0.url?.standardizedFileURL.path })
        return RunningApps.regular().filter { app in
            guard let p = app.bundleURL?.standardizedFileURL.path else { return true }
            return !pinned.contains(p)
        }
    }

    /// Re-reads the open apps. Returns true when the cells changed (the caller re-lays out).
    @discardableResult
    func refreshRunningApps() -> Bool {
        guard hasRunningSection else { return false }
        let apps = runningSection(for: items)
        guard apps.map(\.processIdentifier) != runningPIDs else { return false }
        rebuildCells(running: apps)
        return true
    }

    private func rebuildCells(running apps: [NSRunningApplication]) {
        // Stored cell indices go stale when the cells change (e.g. an app quits while the mouse is down).
        let draggedID = dragSourceIndex.flatMap { cells.indices.contains($0) ? cells[$0].itemID : nil }
        var old: [UUID: DockItemCell] = [:]
        var oldRunning: [pid_t: DockItemCell] = [:]
        var search: DockItemCell?
        for c in cells {
            c.hovered = false
            c.pressed = false
            c.dropTarget = false
            if let id = c.itemID { old[id] = c }
            else if let app = c.runningApp { oldRunning[app.processIdentifier] = c }
            else if c.kind == .search { search = c }
        }
        var next: [DockItemCell] = []
        let s = search ?? DockItemCell(kind: .search, item: nil, metrics: metrics)
        s.update(metrics: metrics)
        next.append(s)
        for item in items {
            if let c = old.removeValue(forKey: item.id), c.kind == .item(item.kind) {
                c.update(metrics: metrics)
                if c.item != item { c.update(item: item) }
                next.append(c)
            } else {
                let c = DockItemCell(kind: .item(item.kind), item: item, metrics: metrics)
                c.onWidgetChange = { [weak self] in self?.controller?.widgetChanged() }
                c.setWidgetActive(widgetsActive)
                next.append(c)
            }
            if item.kind == .runningApps {
                for app in apps {
                    if let c = oldRunning.removeValue(forKey: app.processIdentifier) {
                        c.update(metrics: metrics)
                        next.append(c)
                    } else {
                        next.append(DockItemCell(runningApp: app, metrics: metrics))
                    }
                }
            }
        }
        for c in old.values { c.teardownWidget(); c.removeFromSuperview() }
        for c in oldRunning.values { c.removeFromSuperview() }
        cells = next
        for (i, c) in cells.enumerated() where c.kind == .item(.runningApps) {
            c.showsDividerLine = !(i > 0 && cells[i - 1].kind == .item(.separator))
        }
        runningPIDs = hasRunningSection ? apps.map(\.processIdentifier) : []
        hoverIndex = nil
        pressIndex = nil
        dropTargetIndex = nil
        dragSourceIndex = draggedID.flatMap { id in cells.firstIndex { $0.itemID == id } }
        reparentCells()
        updateBadges()
        controller.map { applyAppBadges(DockBadgeMonitor.shared.labels(enabled: $0.badgesEnabled)) }
    }

    // MARK: Widgets

    /// setActive(true) while the dock is on screen.
    func setWidgetsActive(_ on: Bool) {
        widgetsActive = on
        for c in cells { c.setWidgetActive(on) }
    }

    func teardownWidgets() {
        for c in cells { c.setWidgetActive(false); c.teardownWidget() }
    }

    // MARK: Badges

    /// Bundle ids of running app items / open-apps cells (for the badge poller).
    func badgeBundleIDs() -> [String] {
        cells.compactMap { c -> String? in
            guard let id = c.bundleID else { return nil }
            return c.kind == .running || (c.kind == .item(.app) && c.running) ? id : nil
        }
    }

    func applyAppBadges(_ labels: [String: String]) {
        for c in cells where c.kind == .running || c.kind == .item(.app) {
            c.appBadge = c.bundleID.flatMap { labels[$0] }
        }
    }

    func apply(geometry g: DockGeometry, position p: CGFloat, animated: Bool = false) {
        geometry = g
        position = p
        overflow = g.overflow
        if overflow { focus = nil }
        reparentCells()
        relayout(animated: animated)
    }

    private func reparentCells() {
        let host: NSView = overflow ? docView : slider
        docView.vertical = metrics.vertical
        for c in cells where c.superview !== host {
            c.removeFromSuperview()
            host.addSubview(c)
        }
        scrollView.isHidden = !overflow
    }

    func updateBadges() {
        let count = ShelfController.shared.count
        for c in cells where c.kind == .item(.shelf) { c.badgeCount = count }
    }

    func refreshItemStates() {
        for c in cells { c.refreshItem() }
        updateRunning()
    }

    func updateRunning() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.standardizedFileURL.path })
        for c in cells where c.kind == .item(.app) {
            c.running = c.item?.url.map { running.contains($0.standardizedFileURL.path) } ?? false
        }
    }

    #if DEV
    func debugLayout() -> String {
        cells.enumerated().map { i, c in
            let f = window.map { $0.convertToScreen(c.convert(c.iconRect, to: nil)) } ?? .zero
            var line = "  [\(i)] \(c.kind) “\(c.displayName)” icon=\(NSStringFromRect(f.integral)) size=\(Int(c.iconSize))"
            if c.running { line += " running" }
            if let b = c.badgeText { line += " badge=\(b)" }
            if let w = c.widget { line += " " + "widget(\(type(of: w)))" }
            else if c.kind == .item(.widget) { line += " widget=fallback-tile" }
            if c.isDivider { line += " " + c.debugLine }
            if c.kind == .item(.group) { line += " children=\(c.item?.children?.count ?? 0)" }
            return line
        }.joined(separator: "\n")
    }
    #endif

    // MARK: Layout

    private var kinds: [DockCellKind] { cells.map(\.kind) }

    /// Panel-local along coordinate ↔ `u`.
    private func localAlong(_ u: CGFloat, _ g: DockGeometry) -> CGFloat {
        metrics.vertical ? g.screenAlong(u) - g.panelFrame.minY : g.screenAlong(u) - g.panelFrame.minX
    }
    private func uFromLocal(_ p: NSPoint, _ g: DockGeometry) -> CGFloat {
        metrics.vertical ? g.alongMax - (p.y + g.panelFrame.minY) : (p.x + g.panelFrame.minX) - g.alongMin
    }

    /// After an animation (or an interrupted one, e.g. a quick ⌘-double-click) snap the shadow layer back
    /// onto the glass so the darkened area can't end up shorter than the dock background.
    private func syncBackgroundLayers() {
        let bg = bgContainer.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if bgShadow.frame != bg { bgShadow.frame = bg }
        bgShadow.layer?.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: bg.size),
                                            cornerWidth: Theme.dockCornerRadius, cornerHeight: Theme.dockCornerRadius, transform: nil)
        CATransaction.commit()
        markNeedsDisplay(bgView)
    }

    private var layoutGeneration = 0

    func relayout(animated: Bool, duration: CGFloat? = nil) {
        guard let g = geometry else { return }
        layoutGeneration &+= 1
        let gen = layoutGeneration
        let duration = duration ?? 0.2 * motionFactor
        let m = metrics
        let gap = gapCell.map { DockLayoutEngine.Gap(index: $0, length: m.itemAlong) }
        let L = DockLayoutEngine.layout(kinds: kinds, metrics: m, available: g.available, position: position,
                                        focus: overflow ? nil : focus, gap: gap, collapsed: dragSourceIndex)
        // Like the macOS Dock: magnification only grows the icons; the glass keeps its resting size.
        // (Resizing the glass on every pointer move made its blur lag behind and look cut off.)
        let rest = (focus == nil || overflow) ? L
            : DockLayoutEngine.layout(kinds: kinds, metrics: m, available: g.available, position: position,
                                      focus: nil, gap: gap, collapsed: dragSourceIndex)
        // With magnification the glass is sized once for the largest the row can get (pointer on the first
        // or last icon), so it never changes while hovering and nothing pokes out at the ends.
        var bgStart = rest.bgStart, bgEnd = rest.bgEnd
        if m.magnify && !overflow, let first = rest.starts.indices.first, let last = rest.starts.indices.last {
            for i in [first, last] {
                let f = rest.starts[i] + rest.lengths[i] / 2
                let M = DockLayoutEngine.layout(kinds: kinds, metrics: m, available: g.available, position: position,
                                                focus: f, gap: gap, collapsed: dragSourceIndex)
                bgStart = min(bgStart, M.bgStart); bgEnd = max(bgEnd, M.bgEnd)
            }
        }
        let bgLocal = g.bgFrame.offsetBy(dx: -g.panelFrame.minX, dy: -g.panelFrame.minY)
        let appearing = Set(cells.indices.filter { cells[$0].frame == .zero })

        // Background along range.
        var bg = bgLocal
        if !overflow {
            let a = localAlong(bgStart, g), b = localAlong(bgEnd, g)
            // Never wider than the panel itself (the window would clip it).
            let limit = m.vertical ? bounds.height : bounds.width
            let lo = max(0, min(a, b)), hi = min(limit, max(a, b))
            if m.vertical { bg.origin.y = lo; bg.size.height = hi - lo } else { bg.origin.x = lo; bg.size.width = hi - lo }
        }

        // Hit area: background plus the gap to the screen edge.
        var hit = bg
        switch m.edge {
        case .left: hit.size.width = bg.maxX; hit.origin.x = 0
        case .right: hit.size.width = bounds.width - bg.minX
        case .bottom: hit.size.height = bg.maxY; hit.origin.y = 0
        case .top: hit.size.height = bounds.height - bg.minY
        }

        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(animated ? duration : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? duration : 0
            ctx.allowsImplicitAnimation = animated
            if bgContainer.frame != bg || hitFill.frame != hit {
                hitFill.frame = hit
                bgContainer.frame = bg
                bgShadow.frame = bg
            }
            bgShadow.layer?.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: bg.size),
                                                cornerWidth: Theme.dockCornerRadius, cornerHeight: Theme.dockCornerRadius, transform: nil)

            // Cells: in slider coordinates (fit) or document coordinates (overflow).
            let crossMin: CGFloat, crossMax: CGFloat
            if overflow {
                scrollView.frame = bg
                let docLen = (L.starts.last.map { $0 + (L.lengths.last ?? 0) } ?? 0) + DockMetrics.alongPad - L.bgStart
                let size = m.vertical ? NSSize(width: bg.width, height: max(docLen, bg.height))
                                      : NSSize(width: max(docLen, bg.width), height: bg.height)
                docView.setFrameSize(size)
                crossMin = 0
                crossMax = m.vertical ? bg.width : bg.height
            } else {
                crossMin = m.vertical ? bg.minX : bg.minY
                crossMax = m.vertical ? bg.maxX : bg.maxY
            }
            let empty = !kinds.contains(where: { if case .item = $0 { return true }; return false })
            emptyHint.isHidden = !empty
            if empty {
                emptyHint.stringValue = Rihtim.L("Buraya\nsürükle", "Drop\nhere")   // `L` is shadowed by the layout here
                let room = DockMetrics.emptyDropAlong(m)
                let h: CGFloat = 34
                emptyHint.frame = m.vertical
                    ? NSRect(x: bg.minX, y: bg.minY + DockMetrics.alongPad + (room - h) / 2, width: bg.width, height: h)
                    : NSRect(x: bg.maxX - DockMetrics.alongPad - room, y: bg.midY - h / 2, width: room, height: h)
            }
            var frames: [NSRect] = []
            for (i, c) in cells.enumerated() {
                let s = L.iconSizes[i]
                let len = L.lengths[i]
                let cross = c.crossExtent(iconSize: s)
                let crossOrigin: CGFloat
                switch m.edge {
                case .left, .bottom: crossOrigin = crossMin + DockMetrics.crossPad
                case .right, .top: crossOrigin = crossMax - DockMetrics.crossPad - cross
                }
                if overflow {
                    let u = L.starts[i] - L.bgStart
                    frames.append(m.vertical ? NSRect(x: crossOrigin, y: u, width: cross, height: len)   // docView is flipped
                                             : NSRect(x: u, y: crossOrigin, width: len, height: cross))
                } else {
                    let a = localAlong(L.starts[i], g), b = localAlong(L.starts[i] + len, g)
                    frames.append(m.vertical ? NSRect(x: crossOrigin, y: min(a, b), width: cross, height: len)
                                             : NSRect(x: min(a, b), y: crossOrigin, width: len, height: cross))
                }
            }
            for (i, c) in cells.enumerated() {
                if animated && appearing.contains(i) {
                    // New cell (app launched, item added): appear in place instead of flying in from the corner.
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    NSAnimationContext.runAnimationGroup { inner in
                        inner.duration = 0
                        inner.allowsImplicitAnimation = false
                        c.place(frame: frames[i], iconSize: L.iconSizes[i])
                        c.alphaValue = 0
                    }
                    CATransaction.commit()
                    c.animator().alphaValue = 1
                    continue
                }
                c.place(frame: frames[i], iconSize: L.iconSizes[i])
                c.alphaValue = i == dragSourceIndex ? 0 : 1
            }
        } completionHandler: { [weak self] in
            // Only the newest layout pass snaps the layers (hover relayouts overlap constantly).
            guard let self, self.layoutGeneration == gen else { return }
            self.syncBackgroundLayers()
        }
        CATransaction.commit()
        // Redraw the themed background's drawn parts (hairline) at the new size instead of stretching.
        markNeedsDisplay(bgView)
    }

    private func markNeedsDisplay(_ v: NSView) {
        v.needsDisplay = true
        for s in v.subviews { markNeedsDisplay(s) }
    }

    /// Slide offset for the hidden state (content fully past the screen edge).
    func hiddenOffset() -> NSPoint {
        let bg = bgContainer.frame
        switch metrics.edge {
        case .left: return NSPoint(x: -(bg.maxX + 2), y: 0)
        case .right: return NSPoint(x: bounds.width - bg.minX + 2, y: 0)
        case .bottom: return NSPoint(x: 0, y: -(bg.maxY + 2))
        case .top: return NSPoint(x: 0, y: bounds.height - bg.minY + 2)
        }
    }

    // MARK: Hit testing helpers

    private func cellIndex(at p: NSPoint) -> Int? {
        for (i, c) in cells.enumerated() where i != dragSourceIndex && !c.isDivider {
            let r = c.superview.map { convert(c.frame, from: $0) } ?? c.frame
            if r.contains(p) { return i }
        }
        return nil
    }

    func iconRectOnScreen(_ c: DockItemCell) -> NSRect {
        guard let w = window else { return .zero }
        return w.convertToScreen(c.convert(c.iconRect, to: nil))
    }

    func cell(for id: UUID) -> DockItemCell? { cells.first { $0.itemID == id } }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) {
        controller?.mouseInDock(true)
        updateHover(convert(event.locationInWindow, from: nil), animated: true)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(convert(event.locationInWindow, from: nil), animated: false)
    }

    override func mouseExited(with event: NSEvent) {
        clearHover(animated: true)
        controller?.mouseInDock(false)
    }

    func clearHover(animated: Bool) {
        if let h = hoverIndex, h < cells.count { cells[h].hovered = false }
        hoverIndex = nil
        DockHoverBubble.shared.hide()
        if focus != nil {
            focus = nil
            relayout(animated: animated, duration: 0.2 * motionFactor)
        }
    }

    private var lastBubbleIndex: Int?

    private func updateHover(_ p: NSPoint, animated: Bool) {
        guard let g = geometry, dragSourceIndex == nil, pressIndex == nil else { return }
        if metrics.magnify && !overflow {
            let f = uFromLocal(p, g)
            if focus != f {
                focus = f
                relayout(animated: animated, duration: 0.12 * motionFactor)
            }
        }
        let idx = cellIndex(at: p)
        if idx != hoverIndex {
            if let h = hoverIndex, h < cells.count { cells[h].hovered = false }
            hoverIndex = idx
            // With magnification the growing icon is the feedback (like the native Dock).
            if let idx, !(metrics.magnify && !overflow) || cells[idx].kind == .search { cells[idx].hovered = true }
        }
        if let idx {
            let c = cells[idx]
            if !metrics.labels || c.isLabelTruncated || c.kind == .search {
                DockHoverBubble.shared.show(c.displayName, anchor: iconRectOnScreen(c), edge: metrics.edge, appearance: Theme.appearance)
            } else {
                DockHoverBubble.shared.hide()
            }
        } else {
            DockHoverBubble.shared.hide()
        }
    }

    #if DEV
    /// Debug: magnify / hover as if the pointer were at `fraction` of the dock's length.
    func debugHover(fraction: CGFloat) {
        guard let g = geometry else { return }
        let L = DockLayoutEngine.layout(kinds: kinds, metrics: metrics, available: g.available, position: position)
        let u = L.bgStart + (L.bgEnd - L.bgStart) * fraction
        let along = localAlong(u, g)
        let bg = bgContainer.frame
        let p = metrics.vertical ? NSPoint(x: bg.midX, y: along) : NSPoint(x: along, y: bg.midY)
        updateHover(p, animated: true)
    }
    #endif

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        let p = convert(event.locationInWindow, from: nil)
        mouseDownPoint = p
        pressIndex = cellIndex(at: p)
        if let i = pressIndex { cells[i].pressed = true }
        DockHoverBubble.shared.hide()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let i = pressIndex, cells.indices.contains(i), dragSourceIndex == nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard hypot(p.x - mouseDownPoint.x, p.y - mouseDownPoint.y) > 5 else { return }
        let c = cells[i]
        guard let id = c.itemID else { return }
        c.pressed = false
        pressIndex = nil
        beginReorderDrag(cellIndex: i, id: id, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let i = pressIndex else { return }
        pressIndex = nil
        guard cells.indices.contains(i) else { return }
        let c = cells[i]
        c.pressed = false
        let p = convert(event.locationInWindow, from: nil)
        if cellIndex(at: p) == i { controller?.activate(c) }
        updateHover(p, animated: false)
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let idx = cellIndex(at: p) ?? cells.indices.first { i in
            let c = cells[i]; let r = c.superview.map { convert(c.frame, from: $0) } ?? c.frame
            return c.isDivider && r.contains(p)
        }
        clearHover(animated: false)
        controller?.showMenu(for: idx.map { cells[$0] }, event: event, in: self)
    }

    override func scrollWheel(with event: NSEvent) {
        guard overflow else { return }
        let clip = scrollView.contentView
        var o = clip.bounds.origin
        let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 8
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        let doc = docView.frame.size
        if metrics.vertical {
            o.y = max(0, min(doc.height - clip.bounds.height, o.y - dy))
        } else {
            let d = abs(dx) > abs(dy) ? dx : dy
            o.x = max(0, min(doc.width - clip.bounds.width, o.x - d))
        }
        clip.scroll(to: o)
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: Reorder (drag source)

    private func beginReorderDrag(cellIndex i: Int, id: UUID, event: NSEvent) {
        let c = cells[i]
        let pb = NSPasteboardItem()
        pb.setString(id.uuidString, forType: .rihtimDockItem)
        // Items that came from the Desktop can be dragged back out: Finder moves the file
        // (e.g. onto the Desktop) and the item leaves the dock.
        dragOut = nil
        if let u = c.item?.url, DesktopTidy.isStored(u), FileManager.default.fileExists(atPath: u.path) {
            pb.setString(u.absoluteString, forType: .fileURL)
            dragOut = (id, u.path)
        }
        let di = NSDraggingItem(pasteboardWriter: pb)
        di.setDraggingFrame(convert(c.iconRect, from: c), contents: c.dragImage())
        controller?.hold(true)
        dragSourceIndex = i
        gapCell = i
        focus = nil
        clearHover(animated: false)
        relayout(animated: false)
        let session = beginDraggingSession(with: [di], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : (dragOut != nil ? .move : [])
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if let out = dragOut, !operation.isEmpty {
            // Finder moved the file out of ~/Rıhtım → drop the dock item. Checked twice in case Finder is slow.
            for delay in [0.4, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard !FileManager.default.fileExists(atPath: out.path) else { return }
                    guard ConfigStore.shared.settings.docks.contains(where: { $0.items.contains { $0.id == out.id } }) else { return }
                    self?.controller?.remove(out.id)
                }
            }
        }
        dragOut = nil
        dragSourceIndex = nil
        gapCell = nil
        relayout(animated: true)
        controller?.hold(false)
    }

    // MARK: Drop target

    private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    private func internalID(_ info: NSDraggingInfo) -> UUID? {
        info.draggingPasteboard.string(forType: .rihtimDockItem).flatMap(UUID.init(uuidString:))
    }

    /// Cell index (in `cells`) before which a drop at `p` would insert.
    private func insertionCell(at p: NSPoint) -> Int {
        guard let g = geometry else { return cells.count }
        let L = DockLayoutEngine.layout(kinds: kinds, metrics: metrics, available: g.available, position: position,
                                        collapsed: dragSourceIndex)
        var u = uFromLocal(p, g)
        if overflow {
            // Account for scrolling inside the document.
            let docP = docView.convert(p, from: self)
            u = (metrics.vertical ? docP.y : docP.x) + L.bgStart
        }
        for i in cells.indices.dropFirst() where i != dragSourceIndex && cells[i].kind != .running {
            if L.starts[i] + L.lengths[i] / 2 > u { return i }
        }
        return cells.count
    }

    /// Folder / shelf / app cell whose centre region is under `p` (drop *into* it).
    private func dropIntoCell(at p: NSPoint) -> Int? {
        guard let i = cellIndex(at: p), i > 0 else { return nil }
        let c = cells[i]
        guard c.exists else { return nil }
        switch c.kind {
        case .item(.folder), .item(.shelf), .item(.app), .running: break
        default: return nil
        }
        let r = c.superview.map { convert(c.frame, from: $0) } ?? c.frame
        let inset = (metrics.vertical ? r.height : r.width) * 0.2
        let core = metrics.vertical ? r.insetBy(dx: 0, dy: inset) : r.insetBy(dx: inset, dy: 0)
        return core.contains(p) ? i : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !externalDragHold { externalDragHold = true; controller?.hold(true) }
        controller?.mouseInDock(true)
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let p = convert(sender.draggingLocation, from: nil)
        let internalRef = internalID(sender)
        let urls = internalRef == nil ? fileURLs(sender) : []
        guard internalRef != nil || !urls.isEmpty else { setDropState(gap: nil, target: nil); return [] }

        if internalRef == nil, let t = dropIntoCell(at: p) {
            setDropState(gap: nil, target: t)
            switch cells[t].kind {
            case .item(.folder): return NSEvent.modifierFlags.contains(.option) ? .copy : .move
            default: return .generic
            }
        }
        setDropState(gap: insertionCell(at: p), target: nil)
        return internalRef != nil ? .move : .link
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropState(gap: dragSourceIndex, target: nil)
        releaseDragHold()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        releaseDragHold()
    }

    private func releaseDragHold() {
        if externalDragHold { externalDragHold = false; controller?.hold(false) }
    }

    private func setDropState(gap: Int?, target: Int?) {
        if target != dropTargetIndex {
            if let d = dropTargetIndex, d < cells.count { cells[d].dropTarget = false }
            dropTargetIndex = target
            if let target { cells[target].dropTarget = true }
        }
        if gap != gapCell {
            gapCell = gap
            relayout(animated: true, duration: 0.15 * motionFactor)
        }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let p = convert(sender.draggingLocation, from: nil)
        let internalRef = internalID(sender)
        let urls = internalRef == nil ? fileURLs(sender) : []
        let target = dropTargetIndex.flatMap { cells.indices.contains($0) ? $0 : nil }
        // Items index (excluding a dragged source cell) where a new item goes.
        let insertion: Int = {
            let cellIdx = gapCell ?? insertionCell(at: p)
            var n = 0
            for i in cells.indices.dropFirst() where i < cellIdx && i != dragSourceIndex && cells[i].itemID != nil { n += 1 }
            return n
        }()
        setDropState(gap: nil, target: nil)
        dragSourceIndex = nil
        gapCell = nil

        var ok = false
        if let internalRef {
            ok = controller?.moveItem(internalRef, toIndex: insertion) ?? false
        } else if let t = target, let item = cells[t].item {
            ok = controller?.drop(urls, onto: item, copy: NSEvent.modifierFlags.contains(.option)) ?? false
        } else if let t = target, let app = cells[t].runningApp?.bundleURL, !urls.isEmpty {
            FileOps.open(urls, withApplicationAt: app)
            ok = true
        } else if !urls.isEmpty {
            ok = controller?.insert(urls, at: insertion) ?? false
        }
        relayout(animated: true)
        releaseDragHold()
        return ok
    }
}

/// Scroll document for an overflowing dock. Flipped for vertical docks so items run top-down.
final class DockDocView: NSView {
    var vertical = true
    override var isFlipped: Bool { vertical }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
