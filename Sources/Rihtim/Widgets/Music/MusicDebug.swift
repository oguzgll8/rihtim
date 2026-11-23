import AppKit

/// `--music-test` (isolated runs): a window with the music cell at 40/52/72, the peek view in its
/// three shapes and the player content, in light and dark. Controls are always dry-run here.
/// RIHTIM_MUSIC_FIXTURE=<json> feeds a fixed song; RIHTIM_MUSIC_SELFTEST=1 also fires every control
/// once (logged, never sent) and prints the result to stderr.
extension MusicWidgets {
    private static var debugWindow: NSWindow?
    private static var debugModels: [MusicPlayerModel] = []

    static func debugShow() {
        let service = NowPlayingService.shared
        service.dryRun = true
        service.retain()

        let half = NSSize(width: 640, height: 520)
        let win = NSWindow(contentRect: NSRect(x: 80, y: 80, width: half.width * 2, height: half.height),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "Rıhtım — Music test"
        win.isReleasedWhenClosed = false
        let root = NSView(frame: NSRect(origin: .zero, size: win.contentRect(forFrameRect: win.frame).size))
        for (i, name) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            let pane = makePane(size: half, appearance: NSAppearance(named: name))
            pane.frame.origin.x = CGFloat(i) * half.width
            root.addSubview(pane)
        }
        win.contentView = root
        win.center()
        win.orderFrontRegardless()
        debugWindow = win

        if ProcessInfo.processInfo.environment["RIHTIM_MUSIC_SELFTEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { selfTest() }
        }
    }

    private static func makePane(size: NSSize, appearance: NSAppearance?) -> NSView {
        let pane = DebugBackdrop(frame: NSRect(origin: .zero, size: size))
        pane.appearance = appearance
        let dark = appearance?.name == .darkAqua

        let info = NowPlayingService.shared.info
        var paused = info
        paused?.playing = false

        func caption(_ text: String, at p: NSPoint) {
            let l = NSTextField(labelWithString: text)
            l.font = .systemFont(ofSize: 11, weight: .semibold)
            l.textColor = .secondaryLabelColor
            l.frame = NSRect(x: p.x, y: p.y, width: 260, height: 14)
            pane.addSubview(l)
        }

        // Cells: playing / paused / nothing, at 40, 52, 72.
        let rows: [(String, NowPlayingInfo?)] = [(L("Çalıyor", "Playing"), info), (L("Duraklatıldı", "Paused"), paused), (L("Çalan yok", "Nothing playing"), nil)]
        var y = size.height - 40
        for (title, state) in rows {
            caption(title, at: NSPoint(x: 20, y: y))
            var x: CGFloat = 20
            for s in [40, 52, 72] as [CGFloat] {
                let tile = DebugTile(frame: NSRect(x: x, y: y - 14 - s - 22, width: max(s + 12, 66), height: s + 22))
                tile.set(info: state, iconSize: s)
                pane.addSubview(tile)
                x += max(s + 12, 66) + 8
            }
            y -= 14 + 72 + 22 + 18
        }

        // Peek views (only shown while playing): square / tall (left & right edge) / wide (top & bottom).
        caption(L("Kenar önizlemesi", "Edge peek"), at: NSPoint(x: 20, y: y))
        var x: CGFloat = 20
        for s in [NSSize(width: 30, height: 30), NSSize(width: 30, height: 56), NSSize(width: 56, height: 30)] {
            let strip = NSView(frame: NSRect(x: x, y: y - 14 - 64, width: s.width + 12, height: 64))
            strip.wantsLayer = true
            strip.layer?.cornerRadius = 9
            strip.layer?.backgroundColor = (dark ? NSColor(white: 0.12, alpha: 0.7) : NSColor(white: 1, alpha: 0.55)).cgColor
            let peek = MusicPeekView(frame: NSRect(x: 6, y: (64 - s.height) / 2, width: s.width, height: s.height))
            peek.autoresizingMask = []
            strip.addSubview(peek)
            peek.show(info)
            pane.addSubview(strip)
            x += s.width + 12 + 10
        }

        // Player content.
        let model = MusicPlayerModel()
        model.attach()
        model.startClock()
        debugModels.append(model)
        let player = MusicPlayerContent.make(model: model, blending: .withinWindow)
        player.frame.origin = NSPoint(x: size.width - MusicPlayerView.width - 24, y: (size.height - MusicPlayerView.height) / 2)
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        let holder = NSView(frame: player.frame)
        holder.wantsLayer = true
        holder.shadow = shadow
        player.frame.origin = .zero
        holder.addSubview(player)
        pane.addSubview(holder)
        return pane
    }

    private static func selfTest() {
        let s = NowPlayingService.shared
        func log(_ t: String) { FileHandle.standardError.write(Data(("Rıhtım music selftest: " + t + "\n").utf8)) }
        log("mode=\(s.mode) controls=\(s.controlsAvailable) dryRun=\(s.dryRun) info=\(s.info?.title ?? "nil") playing=\(s.info?.playing ?? false)")
        guard let model = debugModels.first else { return }
        let before = s.info?.playing
        model.toggle(); log("toggle → \(s.lastCommandLine.joined(separator: " ")) playing \(String(describing: before)) → \(String(describing: s.info?.playing))")
        model.next(); log("next → \(s.lastCommandLine.joined(separator: " "))")
        model.previous(); log("previous → \(s.lastCommandLine.joined(separator: " "))")
        model.openSource(); log("open → \(s.lastCommandLine.joined(separator: " "))")
        model.toggle()   // back to the original state for screenshots
        let w = MusicWidget()
        for item in w.menuItems() {
            log("menu '\(item.title)' enabled=\((item.target as? NSMenuItemValidation)?.validateMenuItem(item) ?? item.isEnabled)")
        }
        log("label='\(w.label)' peek=\(w.peekView != nil)")
        w.teardown()
        log("done")
    }
}

/// Colourful "desktop" so materials have something to blend with in screenshots.
private final class DebugBackdrop: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let g = CAGradientLayer()
        g.frame = bounds
        g.startPoint = CGPoint(x: 0, y: 1)
        g.endPoint = CGPoint(x: 1, y: 0)
        g.colors = dark
            ? [NSColor(srgbRed: 0.10, green: 0.12, blue: 0.22, alpha: 1).cgColor, NSColor(srgbRed: 0.20, green: 0.10, blue: 0.20, alpha: 1).cgColor]
            : [NSColor(srgbRed: 0.80, green: 0.86, blue: 0.96, alpha: 1).cgColor, NSColor(srgbRed: 0.96, green: 0.86, blue: 0.88, alpha: 1).cgColor]
        layer?.sublayers?.filter { $0 is CAGradientLayer && $0.name == "bg" }.forEach { $0.removeFromSuperlayer() }
        g.name = "bg"
        layer?.insertSublayer(g, at: 0)
    }
}

/// A dock-cell look-alike: the widget's square plus the label underneath.
private final class DebugTile: NSView {
    private let cell = MusicCellView(frame: .zero)
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(cell)
        label.font = Theme.labelFont
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(info: NowPlayingInfo?, iconSize s: CGFloat) {
        cell.autoresizingMask = []
        cell.frame = NSRect(x: (bounds.width - s) / 2, y: 20, width: s, height: s)
        cell.show(info)
        cell.active = true
        label.stringValue = info?.title ?? L("Çalan yok", "Nothing playing")
        label.frame = NSRect(x: 0, y: 2, width: bounds.width, height: 15)
    }
}
