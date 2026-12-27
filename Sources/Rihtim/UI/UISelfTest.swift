#if DEV
import AppKit

/// Developer-only visual checks. Active only for isolated runs (RIHTIM_CONFIG_DIR set) with
/// RIHTIM_UI_DEMO = selftest | widgets | onboarding | swatches | menu. Never runs for real users.
enum UISelfTest {
    private static var keep: [AnyObject] = []

    static func runIfRequested(statusMenu: StatusMenu) {
        guard UIActions.isDryRun, let mode = ProcessInfo.processInfo.environment["RIHTIM_UI_DEMO"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            switch mode {
            case "selftest": selfTest()
            case "widgets": widgetsSelfTest(statusMenu)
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

    /// 1.1 checks: multi-edge layout, adding widgets / groups, link validation, export → import round trip,
    /// and the status menu's Yerleşim / Eklenti ekle submenus. Prints PASS/FAIL lines, then quits.
    private static func widgetsSelfTest(_ statusMenu: StatusMenu) {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            log("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        func edges() -> String { EdgeLayout.enabledEdges.map(\.rawValue).sorted().joined(separator: ",") }

        // Layout: start from left only, add top and right, refuse turning the last one off.
        ConfigStore.shared.update { s in for i in s.docks.indices { s.docks[i].enabled = s.docks[i].edge == .left } }
        if !EdgeLayout.enabledEdges.contains(.left) { EdgeLayout.set(.left, on: true) }
        check("start left", edges() == "left", edges())
        EdgeLayout.toggle(.top)
        EdgeLayout.toggle(.right)
        check("left+top+right", edges() == "left,right,top", edges())
        EdgeLayout.toggle(.left)
        EdgeLayout.toggle(.top)
        check("right only", edges() == "right", edges())
        let refused = !EdgeLayout.set(.right, on: false)
        check("last edge refused", refused && edges() == "right", edges())
        let layoutMenu = StatusMenu.layoutMenu(target: statusMenu, action: #selector(NSObject.description))
        let rows = layoutMenu.items.map { "\($0.title):\($0.state == .on ? "on" : "off"):\($0.isEnabled ? "enabled" : "disabled")" }
        check("menu locks last edge", rows.contains { $0.hasSuffix(":on:disabled") } && rows.filter { $0.contains(":on:") }.count == 1,
              rows.joined(separator: " "))
        EdgeLayout.set(.left, on: true)
        EdgeLayout.set(.right, on: false)
        check("back to left", edges() == "left", edges())

        // Adding: widgets go before a trailing shelf.
        let dockID = WidgetActions.defaultDockID()
        UIActions.addShelf(to: dockID)
        WidgetActions.addWidget(.clock, to: dockID)
        WidgetActions.addWidget(.link, options: ["url": WidgetActions.normalizedLink("apple.com") ?? ""], to: dockID)
        WidgetActions.addRunningApps(to: dockID)
        WidgetActions.addGroup(name: "Araçlar", apps: [URL(fileURLWithPath: "/System/Applications/Calculator.app"),
                                                     URL(fileURLWithPath: "/System/Applications/Notes.app")], to: dockID)
        let items = ConfigStore.shared.settings.docks.first { $0.id == dockID }?.items ?? []
        let kinds = items.map { $0.kind == .widget ? "widget:\($0.widget!.type.rawValue)" : $0.kind.rawValue }
        check("added in order, shelf last", kinds.suffix(5) == ["widget:clock", "widget:link", "runningApps", "group", "shelf"],
              kinds.joined(separator: " "))
        let group = items.last { $0.kind == .group }
        check("group children", group?.customName == "Araçlar" && group?.children?.map(\.kind) == [.app, .app],
              group?.children?.map(\.path).joined(separator: ",") ?? "nil")
        check("running apps flagged", WidgetActions.hasRunningApps(dockID))

        // Link validation.
        let links: [(String, String?)] = [("apple.com", "https://apple.com"), ("  http://x.org/a ", "http://x.org/a"),
                                          ("https://www.ntv.com.tr", "https://www.ntv.com.tr"), ("merhaba", nil),
                                          ("iki kelime.com", nil), ("ftp://x.org", nil), ("", nil)]
        for (raw, want) in links {
            let got = WidgetActions.normalizedLink(raw)
            check("link \"\(raw)\"", got == want, got ?? "nil")
        }
        if let link = items.first(where: { $0.widget?.type == .link })?.widget {
            check("link summary", WidgetOptionText.summary(link) == "apple.com", WidgetOptionText.summary(link))
        }
        check("timer summary", WidgetOptionText.summary(WidgetSpec(type: .timer, options: ["minutes": "50", "break": "10"]))
              == L("50 dk · mola 10 dk", "50 min · 10 min break"))

        // Export → change → import restores, and keeps a backup copy.
        do {
            let exported = try SettingsBackup.exportData()
            let before = ConfigStore.shared.settings
            ConfigStore.shared.update { s in s.docks = []; s.motionSpeed = .slow; s.showBadges = !before.showBadges }
            guard case .success(let decoded) = SettingsBackup.decode(exported) else { check("decode export", false); throw CocoaError(.coderReadCorrupt) }
            let result = SettingsBackup.apply(decoded)
            let after = ConfigStore.shared.settings
            check("import restores docks", after.docks.map(\.id) == before.docks.map(\.id) && after.docks.first?.items.count == before.docks.first?.items.count)
            check("import restores options", after.motionSpeed == before.motionSpeed && after.showBadges == before.showBadges)
            if case .success(let backup) = result {
                let data = (try? Data(contentsOf: backup)) ?? Data()
                let saved = try? JSONDecoder().decode(AppSettings.self, from: data)
                check("backup file", saved?.docks.isEmpty == true && saved?.motionSpeed == .slow, backup.lastPathComponent)
            } else {
                check("backup file", false, "\(result)")
            }
            let reexported = try SettingsBackup.exportData()
            check("round trip identical", reexported == exported, "\(exported.count) vs \(reexported.count) bytes")
        } catch {
            check("export/import", false, "\(error)")
        }
        if case .success = SettingsBackup.decode(Data("{}".utf8)) { check("rejects {}", false) } else { check("rejects {}", true) }
        if case .success = SettingsBackup.decode(Data("not json".utf8)) { check("rejects garbage", false) } else { check("rejects garbage", true) }

        // Status menu: Eklenti ekle lists every library entry.
        statusMenu.menuNeedsUpdate(statusMenu.statusMenu)
        let top = statusMenu.statusMenu.items.map(\.title)
        log("menu: " + top.filter { !$0.isEmpty }.joined(separator: " | "))
        let widgetSub = statusMenu.statusMenu.items.first { $0.submenu != nil && $0.title == L("Eklenti ekle", "Add Widget") }?.submenu
        let subTitles = widgetSub?.items.map(\.title).filter { !$0.isEmpty } ?? []
        log("eklenti ekle: " + subTitles.joined(separator: " | "))
        check("widget submenu complete", subTitles.count >= WidgetRegistry.catalog.count + 3)
        log("signing ad-hoc: \(SigningInfo.isAdHoc)")

        ConfigStore.shared.saveNow()
        log(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        NSApp.terminate(nil)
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
#endif
