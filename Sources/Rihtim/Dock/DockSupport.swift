import AppKit

extension NSScreen {
    /// CGDirectDisplayID, the value stored in `DockDef.screenID`.
    var rihtimDisplayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    var rihtimDisplayIDString: String { String(rihtimDisplayID) }
}

enum DockScreens {
    /// nil = the primary display (the one with the menu bar), not `NSScreen.main` which follows focus.
    static func screen(for id: String?) -> NSScreen? {
        guard let id, !id.isEmpty else { return NSScreen.screens.first }
        return NSScreen.screens.first { $0.rihtimDisplayIDString == id }
    }

    /// Quartz window bounds (origin top-left of the primary display) → Cocoa screen coordinates.
    static func cocoaRect(fromQuartz r: CGRect) -> NSRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    /// True when the frontmost app shows a window covering the whole screen.
    /// Uses only window bounds / owner / layer, which need no Screen Recording permission.
    static func frontmostIsFullscreen(on screen: NSScreen) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid() else { return false }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let sf = screen.frame
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid == front.processIdentifier,
                  let layer = w[kCGWindowLayer as String] as? Int, layer == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b) else { continue }
            let c = cocoaRect(fromQuartz: r)
            if abs(c.minX - sf.minX) < 1, abs(c.minY - sf.minY) < 1,
               abs(c.width - sf.width) < 1, abs(c.height - sf.height) < 1 {
                return true
            }
        }
        return false
    }

    /// Edge of the native macOS Dock (read-only look at its preferences).
    static var nativeDockEdge: DockEdge {
        switch UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") {
        case "left": return .left
        case "right": return .right
        default: return .bottom
        }
    }
    static var nativeDockAutoHides: Bool {
        UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") ?? false
    }
}

enum DockIcons {
    /// Renders `image` into a square bitmap of `points × scale` pixels so the best
    /// representation is picked (crisp on Retina at the largest size we ever show).
    static func render(_ image: NSImage, points: CGFloat, scale: CGFloat, darken: CGFloat = 0, dim: CGFloat = 1) -> CGImage? {
        let px = max(1, Int(ceil(points * scale)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let rect = NSRect(x: 0, y: 0, width: px, height: px)
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.current = g
        g.imageInterpolation = .high
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: dim)
        if darken > 0 {
            NSColor.black.withAlphaComponent(darken).setFill()
            rect.fill(using: .sourceAtop)
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// Shelf icon: an app-style rounded tile with a tray glyph, so it sits naturally
    /// next to real Finder / app icons instead of a bare symbol.
    static let shelf: NSImage = {
        NSImage(size: NSSize(width: 256, height: 256), flipped: false) { _ in
            let body = NSRect(x: 26, y: 26, width: 204, height: 204)
            let path = NSBezierPath(roundedRect: body, xRadius: 46, yRadius: 46)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowOffset = NSSize(width: 0, height: -4)
            shadow.shadowBlurRadius = 8
            shadow.set()
            NSColor(srgbRed: 0.25, green: 0.52, blue: 0.96, alpha: 1).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(colors: [NSColor(srgbRed: 0.45, green: 0.74, blue: 1.0, alpha: 1),
                                NSColor(srgbRed: 0.17, green: 0.45, blue: 0.93, alpha: 1)])?
                .draw(in: path, angle: -90)
            NSColor.white.withAlphaComponent(0.25).setStroke()
            let rim = NSBezierPath(roundedRect: body.insetBy(dx: 1, dy: 1), xRadius: 45, yRadius: 45)
            rim.lineWidth = 2
            rim.stroke()
            let cfg = NSImage.SymbolConfiguration(pointSize: 110, weight: .medium)
                .applying(.init(paletteColors: [.white]))
            if let sym = NSImage(systemSymbolName: "tray.full.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let s = sym.size
                let r = NSRect(x: body.midX - s.width / 2, y: body.midY - s.height / 2 - 4, width: s.width, height: s.height)
                sym.draw(in: r)
            }
            return true
        }
    }()

    /// App-style rounded tile with a white SF Symbol (shared by the shelf look and widget fallbacks).
    static func tile(symbol name: String, top: NSColor, bottom: NSColor, symbolColor: NSColor = .white) -> NSImage {
        NSImage(size: NSSize(width: 256, height: 256), flipped: false) { _ in
            let body = NSRect(x: 26, y: 26, width: 204, height: 204)
            let path = NSBezierPath(roundedRect: body, xRadius: 46, yRadius: 46)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowOffset = NSSize(width: 0, height: -4)
            shadow.shadowBlurRadius = 8
            shadow.set()
            bottom.setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(colors: [top, bottom])?.draw(in: path, angle: -90)
            NSColor.white.withAlphaComponent(0.22).setStroke()
            let rim = NSBezierPath(roundedRect: body.insetBy(dx: 1, dy: 1), xRadius: 45, yRadius: 45)
            rim.lineWidth = 2
            rim.stroke()
            let cfg = NSImage.SymbolConfiguration(pointSize: 104, weight: .medium).applying(.init(paletteColors: [symbolColor]))
            if let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let sz = sym.size
                sym.draw(in: NSRect(x: body.midX - sz.width / 2, y: body.midY - sz.height / 2, width: sz.width, height: sz.height))
            }
            return true
        }
    }

    private static var widgetTiles: [WidgetType: NSImage] = [:]

    /// Placeholder look for a widget whose live view isn't available: the type's symbol on a tile.
    static func widgetTile(_ type: WidgetType?) -> NSImage {
        let t = type ?? .clock
        if let i = widgetTiles[t] { return i }
        func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
        let colors: (NSColor, NSColor)
        switch t {
        case .music: colors = (c(255, 98, 125), c(238, 36, 74))
        case .clock: colors = (c(72, 72, 76), c(28, 28, 30))
        case .date, .calendar: colors = (c(255, 112, 98), c(232, 54, 46))
        case .battery: colors = (c(98, 220, 120), c(36, 170, 70))
        case .cpu: colors = (c(120, 132, 255), c(78, 70, 220))
        case .memory: colors = (c(190, 120, 255), c(132, 64, 214))
        case .timer: colors = (c(255, 178, 64), c(240, 124, 20))
        case .link: colors = (c(90, 190, 255), c(26, 120, 236))
        case .weather: colors = (c(110, 196, 255), c(40, 128, 222))
        }
        let img = tile(symbol: t.symbol, top: colors.0, bottom: colors.1)
        widgetTiles[t] = img
        return img
    }

    /// Group icon: a frosted rounded tile with a 2×2 grid of the first four children's real icons.
    static func group(_ children: [DockItem]) -> NSImage {
        let icons: [NSImage] = children.prefix(4).map { child in
            if let u = child.url, FileManager.default.fileExists(atPath: u.path) { return NSWorkspace.shared.icon(forFile: u.path) }
            return child.icon
        }
        return NSImage(size: NSSize(width: 256, height: 256), flipped: false) { _ in
            let body = NSRect(x: 22, y: 22, width: 212, height: 212)
            let path = NSBezierPath(roundedRect: body, xRadius: 50, yRadius: 50)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
            shadow.shadowOffset = NSSize(width: 0, height: -3)
            shadow.shadowBlurRadius = 7
            shadow.set()
            NSColor(white: 0.62, alpha: 0.42).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(colors: [NSColor(white: 1, alpha: 0.30), NSColor(white: 1, alpha: 0.12)])?.draw(in: path, angle: -90)
            NSColor.white.withAlphaComponent(0.38).setStroke()
            let rim = NSBezierPath(roundedRect: body.insetBy(dx: 1, dy: 1), xRadius: 49, yRadius: 49)
            rim.lineWidth = 2
            rim.stroke()
            let pad: CGFloat = 22, gap: CGFloat = 12
            let side = (body.width - 2 * pad - gap) / 2
            for (i, icon) in icons.enumerated() {
                let col = CGFloat(i % 2), row = CGFloat(i / 2)
                let r = NSRect(x: body.minX + pad + col * (side + gap), y: body.maxY - pad - side - row * (side + gap),
                               width: side, height: side)
                icon.draw(in: r.insetBy(dx: -4, dy: -4), from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
    }

    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .medium) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
}

/// NSMenuItem that runs a closure.
final class DockMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, enabled: Bool = true, state: NSControl.StateValue = .off, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: enabled ? #selector(run) : nil, keyEquivalent: "")
        self.target = self
        self.isEnabled = enabled
        self.state = state
    }
    required init(coder: NSCoder) { fatalError("init(coder:) not used") }
    @objc private func run() { handler() }
}

/// Native-Dock-style name bubble shown next to a hovered icon when labels are off
/// (or the label is truncated).
final class DockHoverBubble {
    static let shared = DockHoverBubble()

    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let bg = NSView()

    private init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.animationBehavior = .none
        let content = NSView()
        content.wantsLayer = true
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 7
        bg.layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: 13, weight: .regular)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingMiddle
        content.addSubview(bg)
        content.addSubview(label)
        panel.contentView = content
    }

    /// `anchor` = icon rect in screen coordinates.
    func show(_ text: String, anchor: NSRect, edge: DockEdge, appearance: NSAppearance?) {
        guard !text.isEmpty else { hide(); return }
        label.stringValue = text
        let textW = ceil((text as NSString).size(withAttributes: [.font: label.font ?? NSFont.systemFont(ofSize: 13)]).width) + 6
        let size = NSSize(width: textW, height: label.intrinsicContentSize.height)
        let w = min(size.width + 20, 420), h: CGFloat = 26
        let gap: CGFloat = 8
        var o = NSPoint.zero
        switch edge {
        case .left: o = NSPoint(x: anchor.maxX + gap, y: anchor.midY - h / 2)
        case .right: o = NSPoint(x: anchor.minX - gap - w, y: anchor.midY - h / 2)
        case .bottom: o = NSPoint(x: anchor.midX - w / 2, y: anchor.maxY + gap)
        case .top: o = NSPoint(x: anchor.midX - w / 2, y: anchor.minY - gap - h)
        }
        if let s = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) {
            o.x = max(s.frame.minX + 4, min(o.x, s.frame.maxX - w - 4))
        }
        panel.appearance = appearance
        let dark = (appearance ?? NSApp.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        bg.layer?.backgroundColor = (dark ? NSColor(white: 0.16, alpha: 0.92) : NSColor(white: 0.28, alpha: 0.9)).cgColor
        bg.layer?.borderColor = NSColor.white.withAlphaComponent(dark ? 0.14 : 0.08).cgColor
        bg.layer?.borderWidth = 0.5
        panel.setFrame(NSRect(x: o.x, y: o.y, width: w, height: h), display: false)
        bg.frame = NSRect(x: 0, y: 0, width: w, height: h)
        label.frame = NSRect(x: 10, y: (h - ceil(size.height)) / 2, width: w - 20, height: ceil(size.height))
        panel.orderFrontRegardless()
    }

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
    }
}

extension NSPasteboard.PasteboardType {
    /// Private type for reordering dock items (other apps ignore it, so a drag-out never removes or moves files).
    static let rihtimDockItem = NSPasteboard.PasteboardType("com.rihtim.dock-item")
}

enum DockItemKinds {
    static func kind(for url: URL) -> ItemKind {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isApplicationKey])
        if v?.isApplication == true || url.pathExtension.lowercased() == "app" { return .app }
        if v?.isDirectory == true && v?.isPackage != true { return .folder }
        return .file
    }
}

/// Apps for the `.runningApps` section: regular (Dock-visible) apps, launch order, without Rıhtım.
enum RunningApps {
    static func regular() -> [NSRunningApplication] {
        let me = getpid()
        let myID = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != me &&
                ($0.bundleIdentifier == nil || $0.bundleIdentifier != myID)
        }
    }

    /// Running app for an `.app` bundle path, if any.
    static func app(forBundlePath path: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL.path == path }
    }

    static func confirmForceQuit(_ app: NSRunningApplication) {
        let name = app.localizedName ?? "?"
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = L("“\(name)” zorla kapatılsın mı?", "Force quit “\(name)”?")
        a.informativeText = L("Kaydedilmemiş değişiklikler kaybolabilir.", "You will lose any unsaved changes.")
        a.addButton(withTitle: L("Zorla çık", "Force Quit"))
        a.addButton(withTitle: L("Vazgeç", "Cancel"))
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn { app.forceTerminate() }
    }

    /// Gizle/Göster + Çık (⌥: Zorla çık…) entries for a running app.
    static func menuItems(for app: NSRunningApplication) -> [NSMenuItem] {
        var out: [NSMenuItem] = []
        if app.isHidden {
            out.append(DockMenuItem(L("Göster", "Show")) { app.unhide() })
        } else {
            out.append(DockMenuItem(L("Gizle", "Hide")) { app.hide() })
        }
        let quit = DockMenuItem(L("Çık", "Quit")) { app.terminate() }
        quit.keyEquivalentModifierMask = []
        let force = DockMenuItem(L("Zorla çık…", "Force Quit…")) { RunningApps.confirmForceQuit(app) }
        force.keyEquivalentModifierMask = [.option]
        force.isAlternate = true
        out.append(quit)
        out.append(force)
        return out
    }
}
