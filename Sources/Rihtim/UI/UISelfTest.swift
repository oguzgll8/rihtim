import AppKit

/// Developer-only visual checks. Active only for isolated runs (RIHTIM_CONFIG_DIR set) with
/// RIHTIM_UI_DEMO = selftest | onboarding | swatches | menu. Never runs for real users.
enum UISelfTest {
    private static var keep: [AnyObject] = []

    static func runIfRequested(statusMenu: StatusMenu) {
        guard UIActions.isDryRun, let mode = ProcessInfo.processInfo.environment["RIHTIM_UI_DEMO"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            switch mode {
            case "selftest": selfTest()
            case "onboarding": Onboarding.show()
            case "swatches": swatches()
            case "menu": openMenu(statusMenu)
            default: NSLog("Rıhtım selftest: unknown mode \(mode)")
            }
        }
    }

    private static func log(_ s: String) {
        print("SELFTEST \(s)")
        fflush(stdout)
    }

    /// Drives the same bindings / views the controls use, then saves and quits.
    private static func selfTest() {
        let m = SettingsModel.shared
        SettingsWindowController.shared.show(tab: .general)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            m.bind(\.appearance).wrappedValue = .dark
            m.bind(\.background).wrappedValue = .solid
            m.bind(\.showLabels).wrappedValue = false
            m.bind(\.revealDelay).wrappedValue = 0.3
            m.bind(\.hideDelay).wrappedValue = 1.0
            log("general settings changed")

            let recorders = HotKeyRecorderRegistry.shared.all
            log("recorders on screen: \(recorders.count)")
            if let r = recorders.first {
                r.startRecording()
                if let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option, .shift],
                                             timestamp: 0, windowNumber: 0, context: nil, characters: "t",
                                             charactersIgnoringModifiers: "t", isARepeat: false, keyCode: 17) {
                    r.handle(ev)
                }
                log("recorded toggle hot key: \(HotKeyFormat.string(ConfigStore.shared.settings.toggleHotKey))")
            }
            // Same combination for the other action must be refused.
            let before = ConfigStore.shared.settings.searchHotKey
            m.bindHotKey(\.searchHotKey, other: \.toggleHotKey).wrappedValue = ConfigStore.shared.settings.toggleHotKey
            log("duplicate refused: \(ConfigStore.shared.settings.searchHotKey == before)")

            m.setLaunchAtLogin(true)
            log("launch at login: \(m.launch.on) msg=\(m.launch.message ?? "-")")

            DesktopIcons.confirmAndApply(hidden: true, window: nil, autoConfirm: true) { ok in
                log("desktop icons hidden (dry run): \(ok)")
            }

            if let first = ConfigStore.shared.settings.docks.first {
                m.bindDock(first.id, \.iconSize, fallback: 52).wrappedValue = 64
                m.bindDock(first.id, \.edge, fallback: .left).wrappedValue = .right
                m.bindDock(first.id, \.position, fallback: 0.5).wrappedValue = 0.3
                UIActions.addSeparator(to: first.id)
                UIActions.addShelf(to: first.id) // no-op when one exists
                ConfigStore.shared.updateDock(first.id) { d in
                    if let i = d.items.firstIndex(where: { $0.kind == .folder }) { d.items[i].customName = "Projeler" }
                    if d.items.count > 1 { d.items.move(fromOffsets: IndexSet(integer: 0), toOffset: 2) }
                }
                let added = UIActions.add([URL(fileURLWithPath: "/System/Applications/Calculator.app"),
                                           URL(fileURLWithPath: "/System/Applications/Calculator.app")], to: first.id)
                log("added apps (dedupe → 1): \(added)")
            }
            let newID = UIActions.newDock()
            m.bindDock(newID, \.name, fallback: "").wrappedValue = "Test"
            log("new dock edge: \(m.dock(newID)?.edge.rawValue ?? "?")")

            SettingsWindowController.shared.show(tab: .docks)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                if let w = SettingsWindowController.shared.settingsWindow, let v = w.contentView {
                    log("docks tab table views: \(tables(in: v).map { "\(type(of: $0)) w=\(Int($0.frame.width))" })")
                }
                ConfigStore.shared.saveNow()
                log("saved \(ConfigStore.shared.fileURL.path)")
                NSApp.terminate(nil)
            }
        }
    }

    /// RIHTIM_SETTINGS_SCROLL=bottom scrolls the settings form down (screenshots of long tabs).
    static func applyScrollRequest(_ window: NSWindow) {
        guard UIActions.isDryRun, ProcessInfo.processInfo.environment["RIHTIM_SETTINGS_SCROLL"] == "bottom" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            func scroll(_ v: NSView) {
                if let sv = v as? NSScrollView, let doc = sv.documentView {
                    let y = doc.isFlipped ? max(0, doc.bounds.height - sv.contentView.bounds.height) : 0
                    sv.contentView.scroll(to: NSPoint(x: 0, y: y))
                    sv.reflectScrolledClipView(sv.contentView)
                }
                v.subviews.forEach(scroll)
            }
            if let v = window.contentView { scroll(v) }
        }
    }

    private static func tables(in v: NSView) -> [NSTableView] {
        ((v as? NSTableView).map { [$0] } ?? []) + v.subviews.flatMap(tables(in:))
    }

    /// Dock + panel backgrounds in all three styles, over the real desktop.
    private static func swatches() {
        let styles: [BackgroundStyle] = [.glass, .solid, .clear]
        let barW: CGFloat = 76, barH: CGFloat = 300, gap: CGFloat = 28
        let panelW: CGFloat = 240
        let width = CGFloat(styles.count) * (barW + gap) + panelW + gap
        let height = barH + 2 * gap
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let origin = NSPoint(x: screen.visibleFrame.midX - width / 2, y: screen.visibleFrame.midY - height / 2)
        let frame = NSRect(origin: origin, size: NSSize(width: width, height: height))
        // A real macOS wallpaper behind the swatches so the glass has something to blur.
        let backdrop = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        let wallpaper = ProcessInfo.processInfo.environment["RIHTIM_UI_WALLPAPER"]
            ?? "/System/Library/Desktop Pictures/.thumbnails/Big Sur Graphic.heic"
        let iv = NSImageView(frame: NSRect(origin: .zero, size: frame.size))
        iv.image = NSImage(contentsOfFile: wallpaper)
        iv.imageScaling = .scaleAxesIndependently
        backdrop.contentView = iv
        backdrop.level = .popUpMenu
        backdrop.orderFrontRegardless()
        keep.append(backdrop)
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY
        log("region \(Int(frame.minX)),\(Int(top)),\(Int(frame.width)),\(Int(frame.height))")

        let w = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = .popUpMenu
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.title = "Rıhtım swatches"
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        w.contentView = content
        let icons: [NSImage] = [
            NSWorkspace.shared.icon(for: .folder),
            NSWorkspace.shared.icon(forFile: "/System/Applications/Notes.app"),
            NSWorkspace.shared.icon(forFile: "/Applications"),
            NSWorkspace.shared.icon(forFile: "/System/Applications/Calculator.app"),
        ]
        var x = gap / 2
        for style in styles {
            let bg = ThemeBackgroundView(role: .dock, frame: NSRect(x: x, y: gap, width: barW, height: barH))
            bg.autoresizingMask = []
            bg.styleOverride = style
            content.addSubview(bg)
            for (i, img) in icons.enumerated() {
                let iv = NSImageView(frame: NSRect(x: x + 12, y: gap + barH - 12 - CGFloat(i + 1) * 64 + 8, width: 52, height: 52))
                iv.image = img
                iv.imageScaling = .scaleProportionallyUpOrDown
                content.addSubview(iv)
            }
            let label = NSTextField(labelWithString: BackgroundStylePicker.name(style))
            label.font = Theme.labelFont
            label.textColor = Theme.labelColor
            label.shadow = Theme.labelShadow(for: style)
            label.alignment = .center
            label.frame = NSRect(x: x, y: gap + 10, width: barW, height: 16)
            content.addSubview(label)
            x += barW + gap
        }
        let panel = ThemeBackgroundView(role: .panel, frame: NSRect(x: x, y: gap, width: panelW, height: barH))
        panel.autoresizingMask = []
        content.addSubview(panel)
        let title = NSTextField(labelWithString: L("Panel (klasör ızgarası)", "Panel (folder grid)"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.frame = NSRect(x: x + 16, y: gap + barH - 34, width: panelW - 32, height: 18)
        content.addSubview(title)
        for i in 0..<6 {
            let iv = NSImageView(frame: NSRect(x: x + 20 + CGFloat(i % 3) * 70, y: gap + barH - 110 - CGFloat(i / 3) * 90, width: 56, height: 56))
            iv.image = icons[i % icons.count]
            content.addSubview(iv)
        }
        w.orderFrontRegardless()
        keep.append(w)
    }

    private static func openMenu(_ statusMenu: StatusMenu) {
        // Menu bar glyph as PNG (the status item itself lives in the system's menu bar window).
        let icon = StatusMenu.templateIcon()
        let big = NSImage(size: NSSize(width: 72, height: 64), flipped: false) { r in
            icon.draw(in: r); return true
        }
        if let tiff = big.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: ConfigStore.shared.directory.appendingPathComponent("status-icon.png"))
        }
        let t = Timer(timeInterval: 4, repeats: false) { _ in statusMenu.statusMenu.cancelTracking() }
        RunLoop.main.add(t, forMode: .common)
        statusMenu.statusButton?.performClick(nil)
    }
}
