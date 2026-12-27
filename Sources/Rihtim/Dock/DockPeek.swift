import AppKit

/// Small non-activating tile at the screen edge that shows a widget's `peekView` (e.g. the music
/// cover) while its auto-hide dock is hidden. It sits a few points inside the edge so the dock's
/// 2 pt trigger strip stays free: hovering the edge still reveals the dock. Clicking it = widget click.
final class DockPeekPanel: NSPanel {
    static let side: CGFloat = 34
    static let edgeInset: CGFloat = 3

    let host = DockPeekView(frame: NSRect(x: 0, y: 0, width: DockPeekPanel.side, height: DockPeekPanel.side))

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: DockPeekPanel.side, height: DockPeekPanel.side),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        isMovable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Frame at `edge` of `screen`, centred on `along` (screen coordinate along the edge).
    static func frame(edge: DockEdge, screen: NSScreen, along: CGFloat) -> NSRect {
        let vf = screen.visibleFrame
        let s = side, i = edgeInset
        let lo = (edge.isVertical ? vf.minY : vf.minX) + 8
        let hi = (edge.isVertical ? vf.maxY : vf.maxX) - 8 - s
        let a = min(max(along - s / 2, lo), max(lo, hi))
        switch edge {
        case .left: return NSRect(x: vf.minX + i, y: a, width: s, height: s)
        case .right: return NSRect(x: vf.maxX - i - s, y: a, width: s, height: s)
        case .bottom: return NSRect(x: a, y: vf.minY + i, width: s, height: s)
        case .top: return NSRect(x: a, y: vf.maxY - i - s, width: s, height: s)
        }
    }
}

final class DockPeekView: NSView {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?

    private let shadowView = NSView()
    private let bg = ThemeBackgroundView(role: .dock)
    private let clip = NSView()
    private weak var content: NSView?
    private var area: NSTrackingArea?
    private var pressed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shadowView.wantsLayer = true
        shadowView.frame = bounds
        shadowView.autoresizingMask = [.width, .height]
        if let l = shadowView.layer {
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = 0.25
            l.shadowRadius = 4
            l.shadowOffset = CGSize(width: 0, height: -1)
            l.shadowPath = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 10, cornerHeight: 10, transform: nil)
        }
        addSubview(shadowView)
        bg.cornerRadius = 10
        bg.frame = bounds
        addSubview(bg)
        clip.wantsLayer = true
        clip.layer?.cornerRadius = 8
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        clip.frame = bounds.insetBy(dx: 2, dy: 2)
        clip.autoresizingMask = [.width, .height]
        addSubview(clip)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = superview.map { convert(point, from: $0) } ?? point
        return bounds.contains(p) ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Hosts the widget's peek view (re-parenting it if it changed).
    func setContent(_ v: NSView) {
        guard v !== content else { return }
        content?.removeFromSuperview()
        content = v
        v.frame = clip.bounds
        v.autoresizingMask = [.width, .height]
        clip.addSubview(v)
    }

    /// The dock's look; the tile keeps its own corners.
    func setStyle(_ s: DockStyle) {
        var s = s
        s.cornerRadius = nil
        if bg.dockStyle != s { bg.dockStyle = s }
    }

    /// Gives the widget's view back (the panel is going away).
    func releaseContent() {
        content?.removeFromSuperview()
        content = nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        alphaValue = 0.75
    }

    override func mouseUp(with event: NSEvent) {
        alphaValue = 1
        guard pressed else { return }
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
}
