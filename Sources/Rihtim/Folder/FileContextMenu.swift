import AppKit

/// OWNER: Folder agent (C). Right-click menu shared by the folder grid, shelf and search.
protocol FileContextMenuTarget: AnyObject {
    func contextOpen(_ entries: [FileEntry])
    func contextQuickLook(_ entries: [FileEntry])
    func contextTrash(_ entries: [FileEntry])
    /// Something opened in another app (Open With / Reveal) — panels usually close.
    func contextDidOpenExternally()
}

/// NSMenuItem that runs a closure (the menu retains the item, the item is its own target).
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, image: NSImage? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        if let image { self.image = image } else if let symbol { self.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

enum FileContextMenu {
    /// Aç · Birlikte aç ▸ · Finder'da göster · Hızlı bakış · Kopyala · (extra) · Çöp sepetine taşı
    static func make(for entries: [FileEntry], target: FileContextMenuTarget, extra: [NSMenuItem],
                     includeTrash: Bool = true) -> NSMenu {
        let menu = NSMenu()
        let live = entries.filter { !$0.missing }
        let urls = live.map(\.url)
        weak var t = target

        let open = ClosureMenuItem(L("Aç", "Open")) { t?.contextOpen(live) }
        open.isEnabled = !live.isEmpty
        menu.addItem(open)

        if let first = live.first, !first.isFolder || live.count == 1 {
            let sub = NSMenu()
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: first.url)
            let def = NSWorkspace.shared.urlForApplication(toOpen: first.url)
            var ordered = apps
            if let def, let i = ordered.firstIndex(of: def) { ordered.remove(at: i); ordered.insert(def, at: 0) }
            for (i, app) in ordered.prefix(30).enumerated() {
                var name = FileManager.default.displayName(atPath: app.path)
                if (name as NSString).pathExtension == "app" { name = (name as NSString).deletingPathExtension }
                if i == 0, def != nil { name += L(" (varsayılan)", " (default)") }
                let icon = NSWorkspace.shared.icon(forFile: app.path)
                icon.size = NSSize(width: 16, height: 16)
                sub.addItem(ClosureMenuItem(name, image: icon) {
                    FileOps.open(urls, withApplicationAt: app)
                    t?.contextDidOpenExternally()
                })
                if i == 0, def != nil, ordered.count > 1 { sub.addItem(.separator()) }
            }
            if !sub.items.isEmpty {
                let with = NSMenuItem(title: L("Birlikte aç", "Open With"), action: nil, keyEquivalent: "")
                with.submenu = sub
                menu.addItem(with)
            }
        }
        menu.addItem(.separator())

        let reveal = ClosureMenuItem(L("Finder'da göster", "Show in Finder")) {
            FileOps.revealInFinder(urls)
            t?.contextDidOpenExternally()
        }
        reveal.isEnabled = !urls.isEmpty
        menu.addItem(reveal)

        let ql = ClosureMenuItem(L("Hızlı bakış", "Quick Look")) { t?.contextQuickLook(live) }
        ql.isEnabled = !urls.isEmpty
        menu.addItem(ql)

        let copy = ClosureMenuItem(L("Kopyala", "Copy")) { FileOps.copyToPasteboard(urls) }
        copy.isEnabled = !urls.isEmpty
        menu.addItem(copy)

        let path = ClosureMenuItem(L("Yolu kopyala", "Copy Path")) { FileOps.copyPaths(urls) }
        path.isEnabled = !urls.isEmpty
        path.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        menu.addItem(path)

        if !extra.isEmpty || includeTrash { menu.addItem(.separator()) }
        extra.forEach(menu.addItem)
        if includeTrash {
            let trash = ClosureMenuItem(L("Çöp sepetine taşı", "Move to Trash")) { t?.contextTrash(live) }
            trash.isEnabled = !urls.isEmpty
            menu.addItem(trash)
        }
        return menu
    }
}
