import AppKit

/// Grid of a `.group` item's children (real icons + names), opened from the group's dock icon.
/// Click a child to open / launch it. Closes on an outside click or Esc. Holds the dock open.
final class GroupPanelController {
    static let shared = GroupPanelController()

    private let panel = RihtimPanel()
    private let monitor = OutsideClickMonitor()
    private let titleLabel = NSTextField(labelWithString: "")
    private let grid = GroupGridView()
    private var root: NSView?
    private var holding = false
    private(set) var itemID: UUID?

    var isOpen: Bool { itemID != nil && panel.isVisible }

    private init() {
        root = panel.installThemedBackground()
        panel.onCancel = { [weak self] in self?.close() }
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = Theme.labelColor
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        root?.addSubview(titleLabel)
        root?.addSubview(grid)
        grid.onOpen = { [weak self] child in
            self?.close()
            FileOps.open(child)
        }
        grid.onCancel = { [weak self] in self?.close() }
    }

    func toggle(item: DockItem, anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        if isOpen && itemID == item.id { close() } else { show(item: item, anchor: anchor, edge: edge, screen: screen) }
    }

    func show(item: DockItem, anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        monitor.bump()
        if FolderPreviewController.shared.isOpen { FolderPreviewController.shared.close() }
        if ShelfController.shared.isOpen { ShelfController.shared.close() }
        let wasOpen = isOpen
        itemID = item.id
        titleLabel.stringValue = item.displayName
        titleLabel.textColor = Theme.labelColor
        let children = item.children ?? []
        grid.set(children)

        let size = grid.fittingSize(for: children.count)
        let pad: CGFloat = 14, titleH: CGFloat = 34
        let w = max(size.width + 2 * pad, 220), h = titleH + size.height + pad
        panel.setFrame(PanelPlacement.frame(size: NSSize(width: w, height: h), anchor: anchor, edge: edge, screen: screen), display: false)
        root?.frame = NSRect(origin: .zero, size: panel.frame.size)
        titleLabel.frame = NSRect(x: pad, y: h - titleH + 6, width: w - 2 * pad, height: 20)
        grid.frame = NSRect(x: (w - size.width) / 2, y: pad, width: size.width, height: size.height)
        grid.needsLayout = true

        if !wasOpen {
            panel.animateIn(from: edge)
            monitor.start(owns: { [weak self] win in win === self?.panel }, onOutside: { [weak self] in self?.close() })
        }
        panel.makeKey()
        panel.makeFirstResponder(grid)
        setHold(true)
    }

    func close() {
        guard itemID != nil else { return }
        itemID = nil
        monitor.stop()
        panel.animateOut {}
        setHold(false)
    }

    /// Opens every child (right-click → Hepsini aç).
    static func openAll(_ item: DockItem) {
        for c in item.children ?? [] where c.exists { FileOps.open(c) }
    }

    private func setHold(_ on: Bool) {
        guard on != holding else { return }
        holding = on
        DockManager.shared.holdOpen(on)
    }

    #if DEV
    var debugState: String {
        "group panel open=\(isOpen) item=\(itemID?.uuidString.prefix(8) ?? "-") frame=\(NSStringFromRect(panel.frame)) children=\(grid.count)"
    }
    #endif
}

/// The children grid: icon + name per cell, hover highlight, click opens.
final class GroupGridView: NSView {
    static let cell = NSSize(width: 88, height: 90)
    static let icon: CGFloat = 54

    var onOpen: ((DockItem) -> Void)?
    var onCancel: (() -> Void)?
    private var children: [DockItem] = []
    private var views: [(icon: NSImageView, label: NSTextField)] = []
    private let highlight = CALayer()
    private var hover: Int?
    private var press: Int?
    private var area: NSTrackingArea?
    private var columns = 1

    var count: Int { children.count }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        highlight.cornerRadius = Theme.hoverCornerRadius
        highlight.cornerCurve = .continuous
        highlight.isHidden = true
        layer?.addSublayer(highlight)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static func columns(for n: Int) -> Int { n <= 4 ? max(1, n) : min(5, Int(ceil(Double(n).squareRoot()))) }

    func fittingSize(for n: Int) -> NSSize {
        let cols = GroupGridView.columns(for: n)
        let rows = max(1, Int(ceil(Double(max(n, 1)) / Double(cols))))
        return NSSize(width: CGFloat(cols) * GroupGridView.cell.width, height: CGFloat(rows) * GroupGridView.cell.height)
    }

    func set(_ items: [DockItem]) {
        for v in views { v.icon.removeFromSuperview(); v.label.removeFromSuperview() }
        views = []
        children = items
        columns = GroupGridView.columns(for: items.count)
        hover = nil
        press = nil
        highlight.isHidden = true
        for child in items {
            let iv = NSImageView()
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.image = child.icon
            iv.alphaValue = child.exists ? 1 : 0.4
            let l = NSTextField(labelWithString: child.displayName)
            l.font = Theme.labelFont
            l.textColor = Theme.labelColor
            l.alignment = .center
            l.lineBreakMode = .byTruncatingTail
            l.maximumNumberOfLines = 2
            l.cell?.truncatesLastVisibleLine = true
            l.cell?.wraps = true
            addSubview(iv)
            addSubview(l)
            views.append((iv, l))
        }
        needsLayout = true
    }

    private func cellRect(_ i: Int) -> NSRect {
        let c = GroupGridView.cell
        return NSRect(x: CGFloat(i % columns) * c.width, y: CGFloat(i / columns) * c.height, width: c.width, height: c.height)
    }

    override func layout() {
        super.layout()
        let s = GroupGridView.icon
        for (i, v) in views.enumerated() {
            let r = cellRect(i)
            v.icon.frame = NSRect(x: r.midX - s / 2, y: r.minY + 6, width: s, height: s)
            v.label.frame = NSRect(x: r.minX + 4, y: r.minY + 6 + s + 3, width: r.width - 8, height: 28)
        }
    }

    private func index(at p: NSPoint) -> Int? {
        children.indices.first { cellRect($0).insetBy(dx: 3, dy: 2).contains(p) }
    }

    private func setHover(_ i: Int?) {
        guard i != hover else { return }
        hover = i
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let i {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                self.highlight.backgroundColor = Theme.hoverColor.cgColor
            }
            highlight.frame = cellRect(i).insetBy(dx: 4, dy: 2)
            highlight.isHidden = false
        } else {
            highlight.isHidden = true
        }
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseMoved(with event: NSEvent) { setHover(index(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHover(nil) }

    override func mouseDown(with event: NSEvent) {
        press = index(at: convert(event.locationInWindow, from: nil))
        if let p = press { views[p].icon.alphaValue = 0.6 }
    }

    override func mouseUp(with event: NSEvent) {
        guard let p = press else { return }
        press = nil
        views[p].icon.alphaValue = children[p].exists ? 1 : 0.4
        guard index(at: convert(event.locationInWindow, from: nil)) == p else { return }
        guard children[p].exists else { NSSound.beep(); return }
        onOpen?(children[p])
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onCancel?()                       // Esc
        case 36, 76: if let h = hover { onOpen?(children[h]) }  // Return / Enter
        case 123, 124, 125, 126:                   // arrows move the highlight
            let n = children.count
            guard n > 0 else { return }
            var i = hover ?? -1
            switch event.keyCode {
            case 123: i = max(0, i - 1)
            case 124: i = min(n - 1, i + 1)
            case 125: i = i < 0 ? 0 : min(n - 1, i + columns)
            default: i = max(0, i - columns)
            }
            setHover(i)
        default: super.keyDown(with: event)
        }
    }
}
