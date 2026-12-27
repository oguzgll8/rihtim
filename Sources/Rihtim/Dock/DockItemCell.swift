import AppKit

/// One icon in the dock (or the search glyph, a separator, a live widget, or one app of the
/// open-apps section). Layer-backed; the icon is a bitmap rendered once at the largest size it can
/// appear (magnified, Retina) so scaling is GPU-cheap and always crisp.
final class DockItemCell: NSView {
    let kind: DockCellKind
    private(set) var item: DockItem?
    /// kind == .running
    private(set) var runningApp: NSRunningApplication?
    /// kind == .item(.widget): created once per cell, torn down when the cell goes away.
    private(set) var widget: DockWidget?
    /// Widget label / badge / peek changed (the dock refreshes its peek panels).
    var onWidgetChange: (() -> Void)?
    /// Bundle id of an app item / running app (badges).
    private(set) var bundleID: String?
    private(set) var metrics: DockMetrics
    private(set) var iconSize: CGFloat
    private(set) var exists = true
    private(set) var displayName = ""

    var hovered = false { didSet { if hovered != oldValue { updateHighlight() } } }
    var pressed = false { didSet { if pressed != oldValue { updateIconContents(); widget?.view.alphaValue = pressed ? 0.62 : 1 } } }
    var dropTarget = false { didSet { if dropTarget != oldValue { updateHighlight() } } }
    var running = false { didSet { if running != oldValue { dotLayer.isHidden = !running } } }
    /// Shelf item count.
    var badgeCount = 0 { didSet { if badgeCount != oldValue { updateBadge() } } }
    /// App notification badge (lsappinfo StatusLabel), nil = none.
    var appBadge: String? { didSet { if appBadge != oldValue { updateBadge() } } }
    private var widgetActive = false
    /// Set by the dock: depends on the dock's own background style.
    var labelShadow = Theme.labelShadow { didSet { label.shadow = labelShadow } }

    private let highlightLayer = CALayer()
    private let iconLayer = CALayer()
    private let dotLayer = CALayer()
    private let lineLayer = CALayer()
    private let label = NSTextField(labelWithString: "")
    private let badge = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let warning = NSImageView()
    private var normalImage: CGImage?
    private var pressedImage: CGImage?
    private var renderedFor: (points: CGFloat, scale: CGFloat) = (0, 0)
    private var sharpen: DispatchWorkItem?

    init(kind: DockCellKind, item: DockItem?, metrics: DockMetrics) {
        self.kind = kind
        self.item = item
        self.metrics = metrics
        self.iconSize = metrics.icon
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        guard let root = layer else { return }
        root.masksToBounds = false

        highlightLayer.cornerRadius = Theme.hoverCornerRadius
        highlightLayer.cornerCurve = .continuous
        highlightLayer.isHidden = true
        root.addSublayer(highlightLayer)

        iconLayer.contentsGravity = .resizeAspect
        iconLayer.minificationFilter = .trilinear
        iconLayer.magnificationFilter = .linear
        root.addSublayer(iconLayer)

        dotLayer.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        dotLayer.cornerRadius = 2
        dotLayer.isHidden = true
        root.addSublayer(dotLayer)

        lineLayer.isHidden = !kind.isDivider
        root.addSublayer(lineLayer)

        label.font = Theme.labelFont
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.truncatesLastVisibleLine = true
        label.isHidden = true
        addSubview(label)

        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.systemRed.cgColor
        badge.isHidden = true
        badgeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        badgeLabel.textColor = .white
        badgeLabel.alignment = .center
        badge.addSubview(badgeLabel)
        addSubview(badge)

        warning.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .bold).applying(.preferringMulticolor()))
        warning.isHidden = true
        addSubview(warning)

        if kind == .item(.app) { bundleID = item?.bundleID }
        NotificationCenter.default.addObserver(self, selector: #selector(itemResolved), name: .rihtimItemResolved, object: nil)
        makeWidgetIfNeeded()
        refreshItem()
        updateColors()
    }

    /// One app of the open-apps section.
    convenience init(runningApp app: NSRunningApplication, metrics: DockMetrics) {
        self.init(kind: .running, item: nil, metrics: metrics)
        runningApp = app
        bundleID = app.bundleIdentifier
        running = true
        dotLayer.isHidden = false
        refreshItem()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    // MARK: Widget

    private func makeWidgetIfNeeded() {
        guard kind == .item(.widget), widget == nil, let item else { return }
        guard let w = WidgetRegistry.make(item) else { return }
        widget = w
        w.onChange = { [weak self] in
            if Thread.isMainThread { self?.widgetDidChange() } else { DispatchQueue.main.async { self?.widgetDidChange() } }
        }
        w.view.frame = iconRect
        addSubview(w.view, positioned: .below, relativeTo: label)
        iconLayer.isHidden = true
        if widgetActive { w.setActive(true) }
    }

    private func widgetDidChange() {
        guard widget != nil else { return }
        refreshItem()
        updateBadge()
        onWidgetChange?()
    }

    /// true while the dock is on screen.
    func setWidgetActive(_ on: Bool) {
        guard on != widgetActive else { return }
        widgetActive = on
        widget?.setActive(on)
    }

    func teardownWidget() {
        guard let w = widget else { return }
        widget = nil
        w.onChange = nil
        w.teardown()
        w.view.removeFromSuperview()
        iconLayer.isHidden = false
    }

    override var isFlipped: Bool { false }
    /// The dock view handles all mouse events itself.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var itemID: UUID? { item?.id }
    var isDivider: Bool { kind.isDivider }
    /// false: the open-apps section follows a separator, which already draws the line.
    var showsDividerLine = true { didSet { lineLayer.isHidden = !(kind.isDivider && showsDividerLine) } }
    #if DEV
    var debugLine: String { "line=\(NSStringFromRect(lineLayer.frame)) hidden=\(lineLayer.isHidden) frame=\(NSStringFromRect(frame)) alpha=\(alphaValue)" }
    #endif
    var isLabelTruncated: Bool {
        !label.isHidden && label.intrinsicContentSize.width > label.frame.width + 0.5
    }

    // MARK: Model

    func update(item newItem: DockItem) {
        let old = item
        let iconChanged = newItem.path != old?.path || newItem.bookmark != old?.bookmark || newItem.kind != old?.kind ||
            newItem.children != old?.children || newItem.widget?.type != old?.widget?.type
        item = newItem
        if iconChanged { normalImage = nil; renderedFor = (0, 0) }
        if kind == .item(.app), iconChanged { bundleID = newItem.bundleID }
        if kind == .item(.widget) {
            if newItem.widget?.type != old?.widget?.type {
                teardownWidget()
                makeWidgetIfNeeded()
                layoutContent()
            } else if let spec = newItem.widget, spec != old?.widget {
                widget?.update(spec: spec)
            }
        }
        refreshItem()
    }

    func update(metrics newMetrics: DockMetrics) {
        guard newMetrics != metrics else { return }
        metrics = newMetrics
        iconSize = newMetrics.icon
        // While the size slider moves, the present picture is stretched; redrawing 20 icons per step stutters.
        sharpen?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sharpen = nil; self?.ensureIcon() }
        sharpen = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        refreshItem()
    }

    /// A network item was looked up in the background (`n.object` = its stored path).
    @objc private func itemResolved(_ n: Notification) {
        guard let item, let path = n.object as? String, ([item] + (item.children ?? [])).contains(where: { $0.path == path }) else { return }
        normalImage = nil
        if kind == .item(.app) { bundleID = item.bundleID }
        refreshItem()
    }

    /// Re-reads existence and name (cheap) and re-renders the icon when needed.
    func refreshItem() {
        if let app = runningApp {
            exists = true
            displayName = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
        } else if let item {
            let ok = item.exists
            if ok != exists { exists = ok; normalImage = nil; renderedFor = (0, 0) }
            if let w = widget, !w.label.isEmpty { displayName = w.label } else { displayName = item.displayName }
        } else {
            exists = true
            displayName = L("Ara", "Search")
        }
        label.stringValue = displayName
        label.isHidden = !(metrics.labels && kind.magnifies && kind != .search)
        warning.isHidden = exists
        iconLayer.opacity = exists ? 1 : 0.4
        setAccessibilityLabel(displayName)
        ensureIcon()
    }

    private func sourceImage() -> NSImage? {
        switch kind {
        case .search, .item(.separator), .item(.runningApps): return nil
        case .item(.shelf): return DockIcons.shelf
        case .item(.widget): return widget == nil ? DockIcons.widgetTile(item?.widget?.type) : nil
        case .item(.group): return DockIcons.group(item?.children ?? [])
        case .running: return runningApp?.icon
        default: return item?.icon
        }
    }

    private func ensureIcon() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        if kind == .search {
            let points: CGFloat = 16
            guard renderedFor != (points, scale) || normalImage == nil else { return }
            renderedFor = (points, scale)
            updateSearchGlyph(scale: scale)
            return
        }
        guard kind.magnifies else { return }
        let points = metrics.icon * (metrics.magnify ? DockMetrics.maxScale : 1)
        guard normalImage == nil || (sharpen == nil && renderedFor != (points, scale)), let img = sourceImage() else { return }
        renderedFor = (points, scale)
        normalImage = DockIcons.render(img, points: points, scale: scale)
        pressedImage = nil
        updateIconContents()
    }

    private func updateSearchGlyph(scale: CGFloat) {
        var color = NSColor.secondaryLabelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor(cgColor: Theme.secondaryLabelColor.cgColor) ?? .gray
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold).applying(.init(paletteColors: [color]))
        if let sym = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            normalImage = DockIcons.render(sym, points: 16, scale: scale)
            pressedImage = nil
            updateIconContents()
        }
    }

    private func updateIconContents() {
        if pressed {
            if pressedImage == nil, let n = normalImage {
                let img = NSImage(cgImage: n, size: NSSize(width: n.width, height: n.height))
                pressedImage = DockIcons.render(img, points: CGFloat(n.width), scale: 1, darken: 0.38)
            }
            iconLayer.contents = pressedImage ?? normalImage
        } else {
            iconLayer.contents = normalImage
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ensureIcon()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderedFor = (0, 0)
        ensureIcon()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
        if kind == .search { renderedFor = (0, 0); ensureIcon() }
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.dotLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.75).cgColor
            self.lineLayer.backgroundColor = Theme.separatorColor.cgColor
            self.highlightLayer.backgroundColor = (self.dropTarget ? Theme.activeColor : Theme.hoverColor).cgColor
        }
        label.textColor = Theme.labelColor
        label.shadow = labelShadow
    }

    private func updateHighlight() {
        updateColors()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        highlightLayer.isHidden = !(hovered || dropTarget) || isDivider
        CATransaction.commit()
    }

    /// Widget badge, else the app's notification badge, else the shelf count.
    var badgeText: String? {
        if let b = widget?.badge, !b.isEmpty { return b }
        if let b = appBadge, !b.isEmpty { return b }
        if badgeCount > 0 { return badgeCount > 99 ? "99+" : "\(badgeCount)" }
        return nil
    }

    private func updateBadge() {
        let text = badgeText
        badge.isHidden = text == nil
        badgeLabel.stringValue = text ?? ""
        layoutContent()
    }

    // MARK: Layout

    /// Size of this cell across the dock for an icon of size `s`.
    func crossExtent(iconSize s: CGFloat) -> CGFloat {
        guard kind.magnifies else { return metrics.cellCross }
        return metrics.vertical ? max(metrics.cellCross, metrics.iconInset * 2 + s) : metrics.cellCross + (s - metrics.icon)
    }

    func place(frame f: NSRect, iconSize s: CGFloat) {
        iconSize = s
        if frame != f { frame = f }
        layoutContent()
    }

    /// Icon rect in cell coordinates.
    var iconRect: NSRect {
        let b = bounds, m = metrics, s = iconSize
        switch kind {
        case .search:
            return NSRect(x: (b.width - 16) / 2, y: (b.height - 16) / 2, width: 16, height: 16)
        case .item(.separator), .item(.runningApps):
            return .zero
        default:
            let labelSpace: CGFloat = m.labels ? DockMetrics.labelHeight : 0
            switch m.edge {
            case .left: return NSRect(x: m.iconInset, y: b.height - 4 - s, width: s, height: s)
            case .right: return NSRect(x: b.width - m.iconInset - s, y: b.height - 4 - s, width: s, height: s)
            case .bottom: return NSRect(x: (b.width - s) / 2, y: labelSpace + 5, width: s, height: s)
            case .top: return NSRect(x: (b.width - s) / 2, y: b.height - 4 - s, width: s, height: s)
            }
        }
    }

    private func layoutContent() {
        let b = bounds
        let ir = iconRect
        iconLayer.frame = ir
        widget?.view.frame = ir
        switch kind {
        case .item(.separator), .item(.runningApps):
            if metrics.vertical {
                let w = min(b.width - 16, metrics.icon * 0.9)
                lineLayer.frame = CGRect(x: (b.width - w) / 2, y: floor(b.height / 2), width: w, height: 1)
            } else {
                let h = min(b.height - 14, metrics.icon * 0.9)
                lineLayer.frame = CGRect(x: floor(b.width / 2), y: (b.height - h) / 2, width: 1, height: h)
            }
            return
        case .search:
            let d: CGFloat = 24
            highlightLayer.frame = CGRect(x: ir.midX - d / 2, y: ir.midY - d / 2, width: d, height: d)
            highlightLayer.cornerRadius = d / 2
            return
        default: break
        }
        var lr = NSRect.zero
        if !label.isHidden {
            let w = metrics.vertical ? metrics.labelWidth - 4 : b.width - 4
            lr = NSRect(x: ir.midX - w / 2, y: ir.minY - 1 - DockMetrics.labelHeight, width: w, height: DockMetrics.labelHeight)
            label.frame = lr
        }
        let hl = (lr == .zero ? ir : ir.union(lr)).insetBy(dx: -4, dy: -3)
        highlightLayer.frame = hl.intersection(b.insetBy(dx: -2, dy: -2))
        highlightLayer.cornerRadius = Theme.hoverCornerRadius

        // Running indicator on the edge side, like the native Dock.
        switch metrics.edge {
        case .left: dotLayer.position = CGPoint(x: max(2.5, metrics.iconInset / 2), y: ir.midY)
        case .right: dotLayer.position = CGPoint(x: b.width - max(2.5, metrics.iconInset / 2), y: ir.midY)
        case .bottom: dotLayer.position = CGPoint(x: ir.midX, y: 2)
        case .top: dotLayer.position = CGPoint(x: ir.midX, y: b.height - 2)
        }

        if !badge.isHidden {
            let ts = badgeLabel.intrinsicContentSize
            let h: CGFloat = 18
            let w = max(h, ceil(ts.width) + 10)
            badge.frame = NSRect(x: ir.maxX - w + 6, y: ir.maxY - h + 4, width: w, height: h)
            badge.layer?.cornerRadius = h / 2
            badgeLabel.frame = NSRect(x: 0, y: (h - ceil(ts.height)) / 2, width: w, height: ceil(ts.height))
        }
        let ws: CGFloat = 18
        warning.frame = NSRect(x: ir.maxX - ws + 3, y: ir.minY - 2, width: ws, height: ws)
    }

    // MARK: Feedback

    /// Small launch bounce away from the screen edge.
    func bounce() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0.4; a.toValue = 1; a.duration = 0.35
            iconLayer.add(a, forKey: "bounce")
            return
        }
        let h = metrics.icon * 0.4
        let path: String, sign: CGFloat
        switch metrics.edge {
        case .left: path = "transform.translation.x"; sign = 1
        case .right: path = "transform.translation.x"; sign = -1
        case .bottom: path = "transform.translation.y"; sign = 1
        case .top: path = "transform.translation.y"; sign = -1
        }
        let a = CAKeyframeAnimation(keyPath: path)
        a.values = [0, h, 0, h * 0.3, 0].map { $0 * sign }
        a.keyTimes = [0, 0.32, 0.62, 0.81, 1]
        let out = CAMediaTimingFunction(name: .easeOut), inn = CAMediaTimingFunction(name: .easeIn)
        a.timingFunctions = [out, inn, out, inn]
        a.duration = 0.6
        iconLayer.add(a, forKey: "bounce")
    }

    /// Image used while dragging this cell.
    func dragImage() -> NSImage {
        if let n = normalImage { return NSImage(cgImage: n, size: iconRect.size) }
        if let v = widget?.view, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            let img = NSImage(size: v.bounds.size)
            img.addRepresentation(rep)
            return img
        }
        return NSImage(size: iconRect.size)
    }
}
