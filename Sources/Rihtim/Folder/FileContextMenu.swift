import AppKit

/// OWNER: Folder agent (C). Right-click menu shared by the folder grid, shelf and search.
protocol FileContextMenuTarget: AnyObject {
    func contextOpen(_ entries: [FileEntry])
    func contextQuickLook(_ entries: [FileEntry])
    func contextTrash(_ entries: [FileEntry])
    /// Something opened in another app (Open With / Reveal) — panels usually close.
    func contextDidOpenExternally()
}

enum FileContextMenu {
    /// Aç · Birlikte aç ▸ · Finder'da göster · Hızlı bakış · Kopyala · (extra) · Çöp sepetine taşı
    static func make(for entries: [FileEntry], target: FileContextMenuTarget, extra: [NSMenuItem],
                     includeTrash: Bool = true) -> NSMenu {
        let menu = NSMenu()
        let live = entries.filter { !$0.missing }
        let urls = live.map(\.url)
        weak var t = target

        menu.addItem(DockMenuItem(L("Aç", "Open"), enabled: !live.isEmpty) { t?.contextOpen(live) })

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
                let entry = DockMenuItem(name) {
                    FileOps.open(urls, withApplicationAt: app)
                    t?.contextDidOpenExternally()
                }
                entry.image = icon
                sub.addItem(entry)
                if i == 0, def != nil, ordered.count > 1 { sub.addItem(.separator()) }
            }
            if !sub.items.isEmpty {
                let with = NSMenuItem(title: L("Birlikte aç", "Open With"), action: nil, keyEquivalent: "")
                with.submenu = sub
                menu.addItem(with)
            }
        }
        menu.addItem(.separator())

        menu.addItem(DockMenuItem(L("Finder'da göster", "Show in Finder"), enabled: !urls.isEmpty) {
            FileOps.revealInFinder(urls)
            t?.contextDidOpenExternally()
        })

        menu.addItem(DockMenuItem(L("Hızlı bakış", "Quick Look"), enabled: !urls.isEmpty) { t?.contextQuickLook(live) })

        menu.addItem(DockMenuItem(L("Kopyala", "Copy"), enabled: !urls.isEmpty) { FileOps.copyToPasteboard(urls) })

        menu.addItem(DockMenuItem(L("Yolu kopyala", "Copy Path"), symbol: "doc.on.clipboard", enabled: !urls.isEmpty) { FileOps.copyPaths(urls) })

        if !extra.isEmpty || includeTrash { menu.addItem(.separator()) }
        extra.forEach(menu.addItem)
        if includeTrash {
            menu.addItem(DockMenuItem(L("Çöp sepetine taşı", "Move to Trash"), enabled: !urls.isEmpty) { t?.contextTrash(live) })
        }
        return menu
    }
}
