#if DEV
import AppKit
import SwiftUI

/// Settings checks for isolated runs (RIHTIM_CONFIG_DIR set), development builds only.
///   RIHTIM_SETTINGS_TEST=logic   PASS/FAIL checks, then quits
///   RIHTIM_SETTINGS_TEST=drag    cost of a slider drag with and without coalescing, then quits
///   RIHTIM_SETTINGS_TEST=looks   window with dock looks over a wallpaper
///   RIHTIM_SETTINGS_TEST=dock    <config>/dock-looks.png: the real first dock in each look, light then dark (needs --show-dock)
///   RIHTIM_SETTINGS_QUERY / _FOCUS / _SIZE=WxH   state of the settings window for screenshots
enum SettingsSelfTest {
    private static let env = ProcessInfo.processInfo.environment
    static var query: String? { UIActions.isDryRun ? env["RIHTIM_SETTINGS_QUERY"] : nil }
    private static var keep: [AnyObject] = []

    static func runIfRequested(statusMenu: StatusMenu) {
        guard UIActions.isDryRun else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if let size = env["RIHTIM_SETTINGS_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                SettingsWindowController.shared.settingsWindow?.setContentSize(NSSize(width: size[0], height: size[1]))
            }
            if let f = env["RIHTIM_SETTINGS_FOCUS"] { SettingsModel.shared.open(SettingsModel.shared.tab, focus: f) }
            switch env["RIHTIM_SETTINGS_TEST"] {
            case "logic": logic(statusMenu)
            case "drag": drag()
            case "looks": looks()
            case "dock": realDock()
            default: break
            }
        }
    }

    private static func log(_ s: String) { print("SETTINGS \(s)"); fflush(stdout) }

    private static func logic(_ statusMenu: StatusMenu) {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            log("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        let store = ConfigStore.shared, m = SettingsModel.shared

        // Search
        func hit(_ q: String) -> String { SettingsEntry.search(q, in: store.settings).map(\.anchor).joined(separator: ",") }
        check("search simge boyutu", hit("simge boy") == "iconSize", hit("simge boy"))
        check("search without Turkish letters", hit("koseyuv") == "" && hit("kose") == "corner", hit("kose"))
        check("search İ/ı", hit("İÇE AKT") == "import" && hit("ice akt") == "import" && hit("kısayolu").contains("toggle") && hit("kisayolu") == hit("kısayolu"), hit("İÇE AKT"))
        check("search English word", hit("wallpaper") == "" && hit("magnif") == "magnification", hit("magnif"))
        check("search nothing", hit("zzz") == "" && hit("  ") == "")

        // Typing in the field, ↓, Return
        SettingsWindowController.shared.show(tab: .general)
        func pump() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }
        func field(_ v: NSView) -> NSSearchField? { (v as? NSSearchField) ?? v.subviews.lazy.compactMap(field).first }
        pump()
        if let f = SettingsWindowController.shared.settingsWindow?.contentView.flatMap(field), let d = f.delegate as? SettingsSearchField.Coordinator {
            f.stringValue = "gecikme"
            d.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: f))
            pump()
            _ = d.control(f, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
            pump()
            _ = d.control(f, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
            check("search field ↓ Return", m.tab == .general && m.focus == "hideDelay", "\(m.tab) \(m.focus ?? "nil")")
        } else { check("search field found", false) }

        // Imported files
        let bad = """
        {"docks":[{"id":"11111111-1111-1111-1111-111111111111","name":"A","iconSize":99999,"position":-4,
          "style":{"tint":"kırmızı","opacity":7,"cornerRadius":-20},
          "items":[{"kind":"widget"},{"kind":"widget","widget":{"type":"timer","options":{"minutes":"9223372036854775807","break":"-3"}}},
                   {"kind":"widget","widget":{"type":"link","options":{"url":"file:///etc/passwd"}}},
                   {"kind":"group","children":[{"kind":"group"},{"kind":"app","path":"/System/Applications/Notes.app"}]}]},
         {"id":"11111111-1111-1111-1111-111111111111","name":"B","iconSize":-1,"position":9,"style":{"tint":"#0A84FF"}}],
         "revealDelay":-5,"hideDelay":1e300,"hotKeyAutoHideAfter":-1,"schemaVersion":2,
         "toggleHotKey":{"keyCode":0,"modifiers":0},"searchHotKey":{"keyCode":4000,"modifiers":256},
         "profileHotKey":{"keyCode":2,"modifiers":4294967295},
         "profiles":[{"id":"22222222-2222-2222-2222-222222222222","name":"P","docks":[{"iconSize":1000}]}]}
        """
        if case .success(let s) = SettingsBackup.decode(Data(bad.utf8)) {
            check("ranges", s.revealDelay == 0 && s.hideDelay == 3 && s.hotKeyAutoHideAfter == 0
                  && s.docks[0].iconSize == 96 && s.docks[1].iconSize == 32 && s.docks[0].position == 0 && s.docks[1].position == 1
                  && s.profiles[0].docks[0].iconSize == 96)
            check("style", s.docks[0].style == DockStyle(opacity: 1, cornerRadius: 0) && s.docks[1].style.tint == "#0A84FF")
            check("duplicate dock id", s.docks[0].id != s.docks[1].id)
            check("items", s.docks[0].items.count == 3 && s.docks[0].items[0].widget?.options == ["minutes": nil, "break": "0"].compactMapValues { $0 }.merging(["minutes": "180"]) { $1 }
                  && s.docks[0].items[1].widget?.options["url"] == nil && s.docks[0].items[2].children?.map(\.kind) == [.app],
                  "\(s.docks[0].items.map { $0.widget?.options ?? [:] })")
            check("shortcuts", s.toggleHotKey == nil && s.searchHotKey == nil && s.profileHotKey?.modifiers == 0x1B00)
            check("live docks get a profile", s.profiles.count == 2 && s.profiles.last?.id == s.activeProfileID && s.profiles.last?.docks.count == 2)
        } else { check("decode bad file", false) }
        let share = """
        {"docks":[{"items":[{"kind":"file","path":"/Volumes/yok/a","bookmark":"AAAA"},{"kind":"file","path":"/tmp/a","bookmark":"AAAA"},
          {"kind":"group","children":[{"kind":"file","path":"/Volumes/yok/b","bookmark":"AAAA"}]}]}],
         "profiles":[{"id":"22222222-2222-2222-2222-222222222222","name":"P","docks":[{"items":[{"kind":"file","path":"/Volumes/yok/c","bookmark":"AAAA"}]}]}]}
        """
        if case .success(let s) = SettingsBackup.decode(Data(share.utf8)) {
            let t = s.withoutVolumeBookmarks()
            check("imported file can't mount a share", t.docks[0].items[0].bookmark == nil && t.docks[0].items[2].children?[0].bookmark == nil
                  && t.profiles[0].docks[0].items[0].bookmark == nil && t.docks[0].items[1].bookmark != nil)
        } else { check("decode share file", false) }
        check("absurd numbers don't crash", MusicArt.time(1e300) == "99:59:59" && MusicArt.time(.nan) == "0:00"
              && WMO.temp(1e300) == "999°" && WMO.temp(-7.4) == "-7°")
        let good = store.settings
        check("a normal file is unchanged", (try? SettingsBackup.exportData(good.sanitized())) == (try? SettingsBackup.exportData(good)))

        // The same repair when the app starts with a damaged config
        try? Data(bad.utf8).write(to: store.fileURL)
        store.load()
        check("damaged config repaired at start", store.settings.docks.map(\.iconSize) == [96, 32] && store.settings.hideDelay == 3)
        try? Data("{".utf8).write(to: store.fileURL)
        store.load()
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: store.directory.path))?.contains { $0.hasPrefix("config.broken-") }
        check("unreadable config is copied", kept == true)
        try? SettingsBackup.exportData(good).write(to: store.fileURL)
        try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: store.fileURL.path)
        store.load()
        store.saveNow()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: store.directory.path)) ?? []
        check("config without read permission is kept", names.contains {
            let p = store.directory.appendingPathComponent($0).path
            return $0.hasPrefix("config.broken-") && (try? FileManager.default.attributesOfItem(atPath: p))?[.posixPermissions] as? Int == 0
        }, names.joined(separator: " "))
        try? SettingsBackup.exportData(good).write(to: store.fileURL)
        store.load()
        check("valid config loads unchanged", (try? SettingsBackup.exportData(store.settings)) == (try? SettingsBackup.exportData(good)))

        // Tint: contrast of the label colour on every tint, bad strings
        var worst = 99.0
        for r in stride(from: 0, through: 255, by: 15) { for g in stride(from: 0, through: 255, by: 15) { for b in stride(from: 0, through: 255, by: 15) {
            let hex = String(format: "#%02X%02X%02X", r, g, b)
            func lin(_ v: Int) -> Double { let x = Double(v) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            let l = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
            let dark = Theme.appearance(for: DockStyle(tint: hex))?.name == .darkAqua
            worst = min(worst, dark ? 1.05 / (l + 0.05) : (l + 0.05) / 0.05)
        } } }
        check("tint contrast ≥ 4.5", worst >= 4.5, String(format: "worst %.2f", worst))
        check("bad tints ignored", ["", "red", "#12", "#GGGGGG", "0A84FF", "#0A84FF00", "#+1234F"].allSatisfy { Theme.color(hex: $0) == nil })
        check("tint round trip", Theme.color(hex: "#0A84FF").flatMap(Theme.hex) == "#0A84FF")
        let v = ThemeBackgroundView(role: .dock, frame: NSRect(x: 0, y: 0, width: 80, height: 300))
        v.dockStyle = DockStyle(cornerRadius: 30)
        let followed = v.drawnRadius
        v.dockStyle = DockStyle(cornerRadius: 90)
        let capped = v.drawnRadius
        v.cornerRadius = 10
        v.dockStyle = DockStyle(tint: "#0A84FF")
        check("corner radius follows dockStyle, else its own", followed == 30 && capped == Theme.maxCornerRadius && v.drawnRadius == 10)

        // Coalescing keeps the last value, also with another write in between
        let id = store.settings.docks[0].id
        for i in 0...40 { m.bindDockSmooth(id, \.iconSize, fallback: 52).wrappedValue = Double(32 + i) }
        check("ticks wait", store.settings.docks[0].iconSize == 52)
        m.bind(\.showLabels).wrappedValue.toggle()
        m.flush()
        check("last value stored", store.settings.docks[0].iconSize == 72 && m.dock(id)?.iconSize == 72)

        // Shortcuts
        let free = HotKeyDef(keyCode: 109, modifiers: 0x1B00), taken = store.settings.toggleHotKey!
        m.bindHotKey(.profile).wrappedValue = taken
        check("same shortcut refused with a reason", store.settings.profileHotKey == nil && m.refusedHotKey?.owner == .toggle)
        m.bindHotKey(.search).wrappedValue = nil
        m.bindHotKey(.profile).wrappedValue = free
        check("free shortcut accepted", store.settings.profileHotKey == free && m.refusedHotKey == nil)

        // Docks
        let n = store.settings.docks.count
        let copy = UIActions.duplicateDock(id)
        check("duplicate", store.settings.docks.count == n + 1 && store.settings.docks[1].id == copy
              && Set(store.settings.docks.flatMap(\.items).map(\.id)).count == store.settings.docks.flatMap(\.items).count, store.settings.docks[1].name)

        // Profiles and the menu
        func menuHasProfiles() -> Bool {
            statusMenu.menuNeedsUpdate(statusMenu.statusMenu)
            return statusMenu.statusMenu.items.contains { $0.title == L("Profil", "Profile") }
        }
        check("no profile menu at first", !menuHasProfiles())
        let liveIDs = store.settings.docks.map(\.id)
        ProfileActions.create("İş", copyingCurrent: false, currentName: "Ana")
        check("create empty", store.settings.profiles.map(\.name) == ["Ana", "İş"] && store.settings.docks.allSatisfy { $0.items.isEmpty } && menuHasProfiles())
        let active = store.settings.activeProfileID!
        ProfileActions.rename(active, to: "  Ofis ")
        ProfileActions.rename(active, to: "   ")
        check("rename", store.settings.profiles[1].name == "Ofis")
        ProfileActions.next()
        check("switch back", store.settings.docks.map(\.id) == liveIDs)

        // Settings' minus button goes through DesktopTidy.remove, which records "Geri al".
        let gone = store.settings.docks[0].items.first { $0.kind == .app }!
        DesktopTidy.remove(gone, fromDock: store.settings.docks[0].id)
        statusMenu.menuNeedsUpdate(statusMenu.statusMenu)
        let undoTitle = DockUndo.shared.menuTitle ?? "nil"
        check("removal can be undone from the menu", statusMenu.statusMenu.items.contains { $0.title == undoTitle }, undoTitle)
        DockUndo.shared.undo()
        check("undo", store.settings.docks[0].items.contains { $0.id == gone.id })

        // Reset and automatic backups
        store.update { $0.revealDelay = 0.9; $0.background = .clear }
        let docksBefore = store.settings.docks.map(\.id)
        check("section not default", !SettingsBackup.Part.general.isDefault(store.settings))
        SettingsBackup.commit { SettingsBackup.Part.general.reset(&$0) }
        check("reset section only", SettingsBackup.Part.general.isDefault(store.settings) && store.settings.background == .clear)
        _ = SettingsBackup.commitResetAll(withDocks: false)
        check("reset all keeps docks and profiles", store.settings.background == .glass && store.settings.docks.map(\.id) == docksBefore && store.settings.profiles.count == 2)
        _ = SettingsBackup.commitResetAll(withDocks: true)
        check("reset docks when chosen", store.settings.docks.count == 1 && store.settings.profiles.isEmpty && store.settings.firstRunDone)
        let backups = SettingsBackup.automaticBackups()
        check("backups listed, newest first", backups.count == 3 && backups[0].docks == docksBefore.count && backups[0].date >= backups[2].date, "\(backups.map(\.id))")
        if let last = backups.last, let d = try? Data(contentsOf: last.url), case .success(let s) = SettingsBackup.decode(d) {
            SettingsBackup.apply(s)
            check("restore", store.settings.docks.map(\.id) == docksBefore && store.settings.revealDelay == 0.9 && store.settings.profiles.count == 2)
        }

        store.saveNow()
        log(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        NSApp.terminate(nil)
    }

    /// 120 slider ticks at 60 Hz on the first dock's icon size: main-thread time and store writes.
    private static func drag() {
        let id = ConfigStore.shared.settings.docks[0].id, m = SettingsModel.shared
        var writes = 0
        keep.append(NotificationCenter.default.addObserver(forName: .rihtimSettingsChanged, object: nil, queue: .main) { _ in writes += 1 })
        func sliders(_ v: NSView) -> [NSSlider] { ((v as? NSSlider).map { [$0] } ?? []) + v.subviews.flatMap(sliders) }
        // The real "Simge boyutu" slider: second on the docks page.
        let all = SettingsWindowController.shared.settingsWindow?.contentView.map(sliders) ?? []
        log("sliders: \(all.map { "\($0.minValue)…\($0.maxValue)=\($0.doubleValue)" })")
        func run(_ name: String, _ set: @escaping (Double) -> Void, done: @escaping () -> Void) {
            writes = 0
            var i = 0, worst = 0.0, last = CACurrentMediaTime()
            let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let start = CACurrentMediaTime()
            let t = Timer(timeInterval: 1 / 60, repeats: true) { t in
                let now = CACurrentMediaTime()
                worst = max(worst, (now - last) * 1000)
                last = now
                set(33 + Double(i % 60))
                i += 1
                guard i == 120 else { return }
                t.invalidate()
                let wall = CACurrentMediaTime() - start
                let busy = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1e6
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    log(String(format: "drag %@: %d store writes, main thread busy %.0f ms, longest gap between ticks %.0f ms, 120 ticks in %.2f s, final value %.0f",
                               name, writes, busy, worst, wall, ConfigStore.shared.settings.docks[0].iconSize))
                    done()
                }
            }
            RunLoop.main.add(t, forMode: .common)
        }
        run("direct", { m.bindDock(id, \.iconSize, fallback: 52).wrappedValue = $0 }) {
            guard all.count > 1 else { NSApp.terminate(nil); return }
            let sl = all[1]
            run("slider", { v in
                sl.doubleValue = sl.minValue + (v - 32) / 64 * (sl.maxValue - sl.minValue)
                sl.sendAction(sl.action, to: sl.target)
            }) { NSApp.terminate(nil) }
        }
    }

    /// Captures only this process's two windows: a wallpaper and the dock panel on top of it.
    private static func realDock() {
        let store = ConfigStore.shared, id = store.settings.docks[0].id
        store.updateDock(id) { $0.items = Array($0.items.prefix(4)) }
        guard let panel = DockManager.shared.controllers[id]?.panel, let screen = panel.screen else { return }
        let area = NSRect(x: screen.frame.maxX - 130, y: screen.frame.midY - 200, width: 130, height: 400)
        let back = NSWindow(contentRect: area, styleMask: [.borderless], backing: .buffered, defer: false)
        back.contentView = NSHostingView(rootView: MiniWallpaper(dark: false))
        back.level = NSWindow.Level(rawValue: panel.level.rawValue - 1)
        back.orderFrontRegardless()
        let looks = [DockStyle(background: .glass), DockStyle(background: .solid), DockStyle(background: .clear),
                     DockStyle(background: .clear, tint: "#C01020"), DockStyle(background: .clear, tint: "#FFD60A"),
                     DockStyle(background: .clear, opacity: 0), DockStyle(background: .clear, tint: "#0A3D91", opacity: 0.6, cornerRadius: 0),
                     DockStyle(background: .clear, opacity: 0.9, cornerRadius: 40), DockStyle(background: .glass, tint: "#0A3D91"),
                     DockStyle(background: .solid, tint: "#FFD60A", cornerRadius: 30)]
        let all = [AppearanceMode.light, .dark].flatMap { a in looks.map { (a, $0) } }
        var shots: [CGImage] = []
        let top = NSScreen.screens[0].frame.maxY - area.maxY
        func next() {
            guard shots.count < all.count else {
                let w = shots[0].width, h = shots[0].height, n = looks.count
                let ctx = CGContext(data: nil, width: w * n, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                for (i, s) in shots.enumerated() { ctx.draw(s, in: CGRect(x: i % n * w, y: i < n ? h : 0, width: w, height: h)) }
                let out = store.directory.appendingPathComponent("dock-looks.png")
                try? NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])?.write(to: out)
                log("wrote \(out.path)")
                NSApp.terminate(nil)
                return
            }
            let (mode, style) = all[shots.count]
            store.update { $0.appearance = mode }
            store.updateDock(id) { $0.style = style }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                var ids = [panel, back].map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
                let list = CFArrayCreate(nil, &ids, ids.count, nil)!
                guard let img = CGImage(windowListFromArrayScreenBounds: CGRect(x: area.minX, y: top, width: area.width, height: area.height),
                                        windowArray: list, imageOption: []) else { log("FAIL capture"); NSApp.terminate(nil); return }
                shots.append(img)
                next()
            }
        }
        next()
    }

    private static func looks() {
        let looks: [(String, DockStyle)] = [
            ("Cam", DockStyle(background: .glass)), ("Cam mavi", DockStyle(background: .glass, tint: "#0A3D91")),
            ("Cam sarı", DockStyle(background: .glass, tint: "#FFD60A")), ("Cam %80", DockStyle(background: .glass, opacity: 0.8)),
            ("Düz", DockStyle(background: .solid)), ("Düz lacivert", DockStyle(background: .solid, tint: "#0A1E4A")),
            ("Düz turuncu", DockStyle(background: .solid, tint: "#FF9F0A")), ("Düz %40", DockStyle(background: .solid, opacity: 0.4)),
            ("Saydam", DockStyle(background: .clear)), ("Saydam kırmızı", DockStyle(background: .clear, tint: "#C01020")),
            ("Köşe 0", DockStyle(background: .solid, cornerRadius: 0)), ("Köşe 40", DockStyle(background: .solid, cornerRadius: 40)),
            ("Kötü renk", DockStyle(background: .solid, tint: "kırmızı")),
        ]
        let h: CGFloat = 230, w: CGFloat = 84, gap: CGFloat = 14
        let width = CGFloat(looks.count) * (w + gap) + gap
        let win = NSWindow(contentRect: NSRect(x: 60, y: 200, width: width, height: h * 2 + gap * 3), styleMask: [.titled], backing: .buffered, defer: false)
        win.title = "Sidepier looks"
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: h * 2 + gap * 3))
        let back = NSHostingView(rootView: MiniWallpaper(dark: false))
        back.frame = root.bounds
        root.addSubview(back)
        for (row, role) in [ThemeBackgroundView.Role.dock, .panel].enumerated() {
            for (i, (name, style)) in looks.enumerated() {
                let box = NSView(frame: NSRect(x: gap + CGFloat(i) * (w + gap), y: gap + CGFloat(1 - row) * (h + gap), width: w, height: h))
                box.appearance = Theme.appearance(for: style)
                let bg = ThemeBackgroundView(role: role, frame: box.bounds)
                bg.blendingMode = .withinWindow
                bg.dockStyle = style
                box.addSubview(bg)
                let icon = NSImageView(frame: NSRect(x: 16, y: h - 70, width: 52, height: 52))
                icon.image = NSWorkspace.shared.icon(for: .folder)
                box.addSubview(icon)
                let label = NSTextField(wrappingLabelWithString: name)
                label.frame = NSRect(x: 4, y: h - 112, width: w - 8, height: 34)
                label.alignment = .center
                label.font = Theme.labelFont
                label.textColor = Theme.labelColor
                label.shadow = Theme.labelShadow(for: style)
                box.addSubview(label)
                root.addSubview(box)
            }
        }
        win.contentView = root
        win.orderFrontRegardless()
        keep.append(win)
    }
}
#endif
