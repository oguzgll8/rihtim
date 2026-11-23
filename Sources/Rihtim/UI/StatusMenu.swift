import AppKit

/// OWNER: UI agent (D). Menu bar icon + menu.
/// Also keeps `NSApp.appearance` in sync with `settings.appearance`, so every Rıhtım
/// window (docks, grids, settings) follows the Sistem / Açık / Koyu choice.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var observer: NSObjectProtocol?

    override init() {
        super.init()
        if let button = item.button {
            button.image = Self.templateIcon()
            button.toolTip = "Rıhtım"
            button.setAccessibilityLabel("Rıhtım")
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
        UISelfTest.runIfRequested(statusMenu: self)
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
        img.accessibilityDescription = "Rıhtım"
        return img
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }

    /// Rıhtım is an accessory app, but while Settings is open it shows a menu bar; this menu also
    /// makes ⌘C / ⌘V / ⌘A work in text fields and ⌘W close windows.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu(title: "Rıhtım")
        app.addItem(withTitle: L("Rıhtım hakkında", "About Rıhtım"), action: #selector(openAbout), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: L("Ayarlar…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: L("Rıhtım'ı gizle", "Hide Rıhtım"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: L("Rıhtım'dan çık", "Quit Rıhtım"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
        menu.addItem(.separator())
        let importItem = add(L("Masaüstündeki klasörleri ekle", "Add Desktop Folders"), #selector(importDesktop))
        importItem.image = symbol("folder.badge.plus")
        let newDock = add(L("Yeni dock…", "New Dock…"), #selector(newDock))
        newDock.image = symbol("plus.rectangle.on.rectangle")
        menu.addItem(.separator())
        let settings = add(L("Ayarlar…", "Settings…"), #selector(openSettings), key: ",")
        settings.image = symbol("gearshape")
        add(L("Rıhtım hakkında", "About Rıhtım"), #selector(openAbout)).image = symbol("info.circle")
        menu.addItem(.separator())
        add(L("Rıhtım'dan çık", "Quit Rıhtım"), #selector(quit), key: "q").image = symbol("power")
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, key: String = "", hotKey: HotKeyDef? = nil) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
        mi.target = self
        if let hotKey {
            mi.keyEquivalent = HotKeyFormat.menuKeyEquivalent(hotKey)
            mi.keyEquivalentModifierMask = HotKeyFormat.eventModifiers(from: hotKey.modifiers)
        } else if !key.isEmpty {
            mi.keyEquivalentModifierMask = .command
        }
        menu.addItem(mi)
        return mi
    }

    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    @objc private func toggleDocks() { DockManager.shared.toggleAll() }
    @objc private func searchFiles() { SearchController.shared.show() }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func openAbout() { SettingsWindowController.shared.show(tab: .about) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func newDock() {
        let id = UIActions.newDock()
        SettingsWindowController.shared.show(tab: .docks, selectDock: id)
    }

    @objc private func importDesktop() {
        let dockID = ConfigStore.shared.settings.docks.first(where: { $0.edge == .left })?.id
            ?? ConfigStore.shared.settings.docks.first?.id
        let n = UIActions.importDesktopFolders(into: dockID)
        let alert = NSAlert()
        alert.icon = AppIcon.image(size: 64)
        if n > 0 {
            alert.messageText = L("\(n) klasör eklendi", n == 1 ? "1 folder added" : "\(n) folders added")
            alert.informativeText = L("Masaüstündeki yeni klasörler dock'a eklendi. Dosyalar yerinden oynamadı.",
                                      "New Desktop folders were added to the dock. No files were moved.")
        } else {
            alert.messageText = L("Eklenecek yeni klasör yok", "No new folders to add")
            alert.informativeText = L("Masaüstündeki tüm klasörler zaten dock'ta.", "Every Desktop folder is already in the dock.")
        }
        alert.addButton(withTitle: L("Tamam", "OK"))
        UIActions.activate()
        alert.runModal()
    }
}
