import AppKit
import Quartz

/// OWNER: Folder agent (C). Shared window plumbing for the folder grid, shelf and search panels.
///
/// The panels are non-activating: opening one never activates Rıhtım or steals the keyboard from
/// the app you are working in. The panel only becomes key when you click into it (search field,
/// or selecting an icon), so ⌘-select + Space / arrows work after an explicit click.
final class RihtimPanel: NSPanel {
    var onCancel: (() -> Void)?
    var allowsKey = true

    init(size: NSSize = NSSize(width: 400, height: 300)) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    /// Theme background (glass/solid/clear per settings, follows changes live) under a rounded,
    /// clipping container; returns the container to put content in.
    @discardableResult
    func installThemedBackground() -> NSView {
        let r = Theme.panelCornerRadius
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        container.wantsLayer = true
        container.layer?.cornerRadius = r
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        let bg = Theme.makePanelBackground()
        bg.frame = container.bounds
        bg.autoresizingMask = [.width, .height]
        if let fx = bg as? NSVisualEffectView, fx.maskImage == nil { fx.maskImage = RihtimPanel.roundedMask(radius: r) }
        container.addSubview(bg)
        appearance = Theme.appearance
        contentView = container
        return container
    }

    static func roundedMask(radius r: CGFloat) -> NSImage {
        let side = r * 2 + 1
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        return img
    }

    // MARK: Animation

    private var closing = false

    /// Fade + small scale from the dock side (fade only with Reduce Motion).
    func animateIn(from edge: DockEdge?) {
        closing = false
        appearance = Theme.appearance
        alphaValue = 0
        orderFrontRegardless()
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduce, let layer = contentView?.layer {
            let b = layer.bounds
            let origin: CGPoint
            switch edge {
            case .left?: origin = CGPoint(x: 0, y: b.midY)
            case .right?: origin = CGPoint(x: b.maxX, y: b.midY)
            case .top?: origin = CGPoint(x: b.midX, y: b.maxY)
            case .bottom?: origin = CGPoint(x: b.midX, y: 0)
            case nil: origin = CGPoint(x: b.midX, y: b.maxY)
            }
            let s: CGFloat = 0.94
            var t = CATransform3DMakeTranslation(origin.x, origin.y, 0)
            t = CATransform3DScale(t, s, s, 1)
            t = CATransform3DTranslate(t, -origin.x, -origin.y, 0)
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = NSValue(caTransform3D: t)
            a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            a.duration = 0.18
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(a, forKey: "rihtimOpen")
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduce ? 0.12 : 0.16
            animator().alphaValue = 1
        }
    }

    func animateOut(_ done: @escaping () -> Void) {
        guard isVisible else { done(); return }
        closing = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self else { return }
            if self.closing {
                self.orderOut(nil)
                self.alphaValue = 1
            }
            self.closing = false
            done()
        })
    }
}

/// Where a panel goes relative to the dock icon that opened it.
enum PanelPlacement {
    /// Inner side of the dock edge, centered on `anchor`, clamped to the screen's visible frame.
    /// `keepTop`: for vertical docks, keep this top y (no jumping while navigating folders).
    static func frame(size: NSSize, anchor: NSRect, edge: DockEdge, screen: NSScreen,
                      gap: CGFloat = 10, keepTop: CGFloat? = nil) -> NSRect {
        let vf = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        var r = NSRect(origin: .zero, size: size)
        switch edge {
        case .left:
            r.origin.x = anchor.maxX + gap
            r.origin.y = keepTop.map { $0 - size.height } ?? (anchor.midY - size.height / 2)
        case .right:
            r.origin.x = anchor.minX - gap - size.width
            r.origin.y = keepTop.map { $0 - size.height } ?? (anchor.midY - size.height / 2)
        case .bottom:
            r.origin.y = anchor.maxY + gap
            r.origin.x = anchor.midX - size.width / 2
        case .top:
            r.origin.y = anchor.minY - gap - size.height
            r.origin.x = anchor.midX - size.width / 2
        }
        r.size.width = min(r.width, vf.width)
        r.size.height = min(r.height, vf.height)
        r.origin.x = min(max(r.minX, vf.minX), vf.maxX - r.width)
        r.origin.y = min(max(r.minY, vf.minY), vf.maxY - r.height)
        return r.integral
    }
}

/// Closes a panel when the user clicks anywhere else. Global mouse monitors need no permission.
final class OutsideClickMonitor {
    private var global: Any?
    private var local: Any?
    private(set) var generation = 0

    /// `owns(window)` → the click belongs to the panel (or its Quick Look); `onOutside` closes.
    func start(owns: @escaping (NSWindow?) -> Bool, onOutside: @escaping () -> Void) {
        stop()
        global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
            onOutside()
        }
        local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self else { return e }
            let w = e.window
            if owns(w) || OutsideClickMonitor.isMenuOrQuickLook(w) { return e }
            // A click on one of our own dock windows: the dock decides (toggle / show another folder).
            // If it did nothing to us within a moment, treat it as an outside click.
            let gen = self.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.global != nil, self.generation == gen else { return }
                onOutside()
            }
            return e
        }
    }

    /// Call when the panel's content changes because of a deliberate action (e.g. show() again).
    func bump() { generation += 1 }

    func stop() {
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
        generation += 1
    }

    static func isMenuOrQuickLook(_ w: NSWindow?) -> Bool {
        guard let w else { return true } // events without a window (menus, status item)
        if w is QLPreviewPanel { return true }
        let cls = NSStringFromClass(type(of: w))
        return cls.contains("Menu") || cls.contains("Popover") || w.level.rawValue >= NSWindow.Level.popUpMenu.rawValue + 1
    }
}

/// Watches one directory for added/removed/renamed entries while a panel shows it. Stopped = zero cost.
final class DirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init?(url: URL, onChange: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename, .link],
                                                            queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.pending?.cancel()
            let w = DispatchWorkItem(block: onChange)
            self.pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    func stop() {
        pending?.cancel()
        source?.cancel()
        source = nil
    }

    deinit { stop() }
}

/// Quick Look for whatever a panel currently has selected. The panel stays key; QL is shown with
/// `orderFront` so Space / arrows keep working in our grid.
final class QuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookController()

    private(set) var urls: [URL] = []
    /// Arrow keys typed while the QL panel itself is key are sent back to the owner.
    weak var keyTarget: NSResponder?

    var isVisible: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    func toggle(_ urls: [URL], keyTarget: NSResponder?) {
        if isVisible { close(); return }
        show(urls, keyTarget: keyTarget)
    }

    func show(_ urls: [URL], keyTarget: NSResponder?) {
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        self.urls = urls
        self.keyTarget = keyTarget
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior.insert(.canJoinAllSpaces)
        if !panel.isVisible, let screen = NSScreen.main {
            let vf = screen.visibleFrame
            let size = NSSize(width: min(900, vf.width * 0.55), height: min(700, vf.height * 0.65))
            panel.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2,
                                  width: size.width, height: size.height).integral, display: false)
        }
        panel.orderFrontRegardless()
        // Ordering front makes QL look for a controller in the responder chain; when our panel is
        // not key it finds none and clears the data source, so (re)claim it afterwards.
        claim(panel)
        DispatchQueue.main.async { [weak self] in
            guard let self, panel.isVisible, !self.urls.isEmpty else { return }
            if panel.dataSource !== self { self.claim(panel) }
        }
    }

    private func claim(_ panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }

    /// Selection changed while QL is open.
    func update(_ urls: [URL]) {
        guard isVisible, !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        self.urls = urls
        panel.dataSource = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }

    func close() {
        guard QLPreviewPanel.sharedPreviewPanelExists() else { return }
        let p = QLPreviewPanel.shared()!
        if p.isVisible { p.orderOut(nil) }
        if p.dataSource === self { p.dataSource = nil }
        urls = []
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { urls[index] as NSURL }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event, event.type == .keyDown, let t = keyTarget else { return false }
        // Arrows/space/esc go to the grid so selection and preview stay in sync.
        if [123, 124, 125, 126, 49, 53].contains(Int(event.keyCode)) {
            t.keyDown(with: event)
            return true
        }
        return false
    }
}
