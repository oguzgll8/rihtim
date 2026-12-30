import AppKit

/// Menu bar icon + menu.
/// Also keeps `NSApp.appearance` in sync with `settings.appearance`, so every Sidepier
/// window (docks, grids, settings) follows the Sistem / Açık / Koyu choice.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var observer: NSObjectProtocol?

    override init() {
        super.init()
        if let button = item.button {
            button.image = Self.templateIcon()
            button.toolTip = "Sidepier"
            button.setAccessibilityLabel("Sidepier")
        }
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        rebuild()
        installMainMenu()
        NSApp.appearance = Theme.appearance
        var lastTurkish = Lang.isTurkish
        observer = NotificationCenter.default.addObserver(forName: .rihtimSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            if NSApp.appearance?.name != Theme.appearance?.name { NSApp.appearance = Theme.appearance }
            if Lang.isTurkish != lastTurkish { lastTurkish = Lang.isTurkish; self?.installMainMenu() }
        }
        #if DEV
        UISelfTest.runIfRequested(statusMenu: self)
        SettingsSelfTest.runIfRequested(statusMenu: self)
        #endif
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Crisp template glyph: a small screen with a dock bar on its left edge (the app's default
    /// layout). SF Symbols only offer bottom-dock glyphs.
    static func templateIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2.5, width: 15, height: 11.5), xRadius: 2.6, yRadius: 2.6)
            screen.lineWidth = 1.4
            screen.stroke()
            NSBezierPath(roundedRect: NSRect(x: 3.6, y: 4.6, width: 3.2, height: 7.3), xRadius: 1.3, yRadius: 1.3).fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Sidepier"
        return img
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }

    /// Sidepier is an accessory app, but while Settings is open it shows a menu bar; this menu also
    /// makes ⌘C / ⌘V / ⌘A work in text fields and ⌘W close windows.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu(title: "Sidepier")
        app.addItem(withTitle: L("Sidepier hakkında", "About Sidepier"), action: #selector(openAbout), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: L("Ayarlar…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: L("Sidepier'i gizle", "Hide Sidepier"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: L("Sidepier'den çık", "Quit Sidepier"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L("Düzen", "Edit"))
        edit.addItem(withTitle: L("Geri Al", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: L("Yinele", "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Kes", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Kopyala", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Yapıştır", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Tümünü Seç", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: L("Pencere", "Window"))
        window.addItem(withTitle: L("Kapat", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: L("Küçült", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    /// For the UI self-test screenshot.
    var statusMenu: NSMenu { menu }
    var statusButton: NSStatusBarButton? { item.button }

    private func rebuild() {
        menu.removeAllItems()
        let s = ConfigStore.shared.settings

        let toggle = add(L("Dock'ları göster/gizle", "Show/Hide Docks"), #selector(toggleDocks), hotKey: s.toggleHotKey)
        toggle.image = symbol("dock.rectangle")
        let search = add(L("Dosya ara…", "Search Files…"), #selector(searchFiles), hotKey: s.searchHotKey)
        search.image = symbol("magnifyingglass")
        if let undo = DockUndo.shared.menuTitle {
            add(undo, #selector(undoRemoval)).image = symbol("arrow.uturn.backward")
        }
        menu.addItem(.separator())
        let layout = NSMenuItem(title: L("Yerleşim", "Layout"), action: nil, keyEquivalent: "")
        layout.image = symbol("rectangle.split.3x1")
        layout.submenu = Self.layoutMenu(target: self, action: #selector(toggleEdge(_:)))
        menu.addItem(layout)
        if !s.profiles.isEmpty {
            let profiles = NSMenuItem(title: L("Profil", "Profile"), action: nil, keyEquivalent: "")
            profiles.image = symbol("square.stack.3d.up")
            profiles.submenu = profileMenu(s)
            menu.addItem(profiles)
        }
        let widgets = NSMenuItem(title: L("Eklenti ekle", "Add Widget"), action: nil, keyEquivalent: "")
        widgets.image = symbol("puzzlepiece.extension")
        widgets.submenu = widgetMenu()
        menu.addItem(widgets)
        add(L("\(DesktopTidy.storeName) klasörünü aç", "Open \(DesktopTidy.storeName) Folder"), #selector(openStore)).image = symbol("folder")
        let newDock = add(L("Yeni dock…", "New Dock…"), #selector(newDock))
        newDock.image = symbol("plus.rectangle.on.rectangle")
        menu.addItem(.separator())
        let settings = add(L("Ayarlar…", "Settings…"), #selector(openSettings), key: ",")
        settings.image = symbol("gearshape")
        add(L("Sidepier hakkında", "About Sidepier"), #selector(openAbout)).image = symbol("info.circle")
        menu.addItem(.separator())
        add(L("Sidepier'den çık", "Quit Sidepier"), #selector(quit), key: "q").image = symbol("power")
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, key: String = "", hotKey: HotKeyDef? = nil, to target: NSMenu? = nil) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
        mi.target = self
        if let hotKey {
            mi.keyEquivalent = HotKeyFormat.menuKeyEquivalent(hotKey)
            mi.keyEquivalentModifierMask = HotKeyFormat.eventModifiers(from: hotKey.modifiers)
        } else if !key.isEmpty {
            mi.keyEquivalentModifierMask = .command
        }
        (target ?? menu).addItem(mi)
        return mi
    }

    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    @objc private func toggleDocks() { DockManager.shared.toggleAll() }
    @objc private func undoRemoval() { DockUndo.shared.undo() }
    @objc private func searchFiles() { SearchController.shared.show() }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func openAbout() { SettingsWindowController.shared.show(tab: .about) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func newDock() {
        let id = UIActions.newDock()
        SettingsWindowController.shared.show(tab: .docks, selectDock: id)
    }

    /// Sol / Sağ / Üst / Alt with checkmarks; several can be on. The last one on is disabled.
    static func layoutMenu(target: AnyObject, action: Selector) -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        let on = EdgeLayout.enabledEdges
        for e in [DockEdge.left, .right, .top, .bottom] {
            let mi = NSMenuItem(title: EdgeLayout.title(e), action: action, keyEquivalent: "")
            mi.target = target
            mi.representedObject = e.rawValue
            mi.state = on.contains(e) ? .on : .off
            if on == [e] {
                mi.isEnabled = false
                mi.toolTip = L("En az bir kenar açık kalmalı.", "At least one edge must stay on.")
            }
            sub.addItem(mi)
        }
        return sub
    }

    @objc private func toggleEdge(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let e = DockEdge(rawValue: raw) else { return }
        EdgeLayout.toggle(e)
    }

    private func profileMenu(_ s: AppSettings) -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        for p in s.profiles {
            let mi = add(p.name, #selector(pickProfile(_:)), to: sub)
            mi.representedObject = p.id
            mi.state = p.id == s.activeProfileID ? .on : .off
        }
        sub.addItem(.separator())
        add(L("Sonraki profil", "Next Profile"), #selector(nextProfile), hotKey: s.profileHotKey, to: sub).isEnabled = s.profiles.count > 1
        add(L("Profilleri yönet…", "Manage Profiles…"), #selector(openProfiles), to: sub)
        return sub
    }

    @objc private func pickProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { ProfileActions.switchTo(id) }
    }

    @objc private func nextProfile() { ProfileActions.next() }
    @objc private func openProfiles() { SettingsWindowController.shared.show(tab: .profiles) }

    /// Every library entry; adds to the first enabled dock.
    private func widgetMenu() -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        let target = ConfigStore.shared.settings.docks.first { $0.enabled }
        if let target, ConfigStore.shared.settings.docks.filter(\.enabled).count > 1 {
            let header = NSMenuItem(title: L("“\(target.name)” dock'una eklenir", "Adds to the “\(target.name)” dock"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            sub.addItem(header)
            sub.addItem(.separator())
        }
        for e in LibraryEntry.widgets + [nil] + LibraryEntry.apps {
            guard let e else { sub.addItem(.separator()); continue }
            let needsMore = e.needsInput || e == .group
            let mi = NSMenuItem(title: e.title + (needsMore ? "…" : ""), action: #selector(addLibraryEntry(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = e.id
            mi.image = e.menuImage()
            mi.toolTip = e.blurb
            if e == .runningApps, let target, WidgetActions.hasRunningApps(target.id) {
                mi.isEnabled = false
                mi.state = .on
            }
            sub.addItem(mi)
        }
        sub.addItem(.separator())
        let all = NSMenuItem(title: L("Tüm eklentiler…", "All Widgets…"), action: #selector(openWidgetLibrary), keyEquivalent: "")
        all.target = self
        sub.addItem(all)
        return sub
    }

    @objc private func addLibraryEntry(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let entry = (LibraryEntry.widgets + LibraryEntry.apps).first(where: { $0.id == id }) else { return }
        let dockID = WidgetActions.defaultDockID()
        switch entry {
        case .group:
            SettingsModel.shared.libraryDockID = dockID
            SettingsWindowController.shared.show(tab: .widgets)
            SettingsModel.shared.wantsGroupEditor = true
        case .runningApps:
            WidgetActions.addRunningApps(to: dockID)
        case .widget(let t):
            if entry.needsInput {
                guard let options = WidgetActions.promptOptions(for: t) else { return }
                WidgetActions.addWidget(t, options: options, to: dockID)
            } else {
                WidgetActions.addWidget(t, to: dockID)
            }
        }
    }

    @objc private func openWidgetLibrary() { SettingsWindowController.shared.show(tab: .widgets) }

    @objc private func openStore() { DesktopTidy.openStoreInFinder() }
}
