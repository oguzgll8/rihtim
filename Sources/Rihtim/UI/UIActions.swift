import AppKit
import ServiceManagement

/// Actions shared by the status menu, settings and onboarding.
enum UIActions {
    /// Isolated test runs (RIHTIM_CONFIG_DIR set) never touch Finder or login items.
    static var isDryRun: Bool {
        !(ProcessInfo.processInfo.environment["RIHTIM_CONFIG_DIR"] ?? "").isEmpty
    }

    /// Writes a line to the console and `<config dir>/dry-run.log`.
    static func dryRunLog(_ line: String) {
        NSLog("Rıhtım [dry-run] \(line)")
        let url = ConfigStore.shared.directory.appendingPathComponent("dry-run.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("\(stamp) \(line)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: url)
        }
    }

    static func kind(for url: URL) -> ItemKind {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        if url.pathExtension.lowercased() == "app" { return .app }
        if v?.isDirectory == true && v?.isPackage != true { return .folder }
        return .file
    }

    /// Adds files / folders / apps, skipping paths already in that dock. Returns how many were added.
    @discardableResult
    static func add(_ urls: [URL], to dockID: UUID) -> Int {
        let urls = DesktopTidy.adopt(urls)   // Desktop items move into ~/Rıhtım
        var added = 0
        ConfigStore.shared.updateDock(dockID) { d in
            var known = Set(d.items.map { $0.url?.standardizedFileURL.resolvingSymlinksInPath().path ?? $0.path })
            // Keep the shelf / trailing separator at the end like FirstRun builds it.
            var insertAt = d.items.count
            while insertAt > 0, [.shelf, .separator].contains(d.items[insertAt - 1].kind) { insertAt -= 1 }
            for u in urls {
                let p = u.standardizedFileURL.resolvingSymlinksInPath().path
                guard !known.contains(p) else { continue }
                known.insert(p)
                d.items.insert(DockItem(kind: kind(for: u), url: u), at: insertAt)
                insertAt += 1
                added += 1
            }
        }
        return added
    }

    /// Creates a dock on the first free edge (left → right → bottom → top). Returns its id.
    @discardableResult
    static func newDock(name: String? = nil, edge: DockEdge? = nil) -> UUID {
        let docks = ConfigStore.shared.settings.docks
        let e = edge ?? freeEdge ?? .right
        let n = name ?? (docks.isEmpty ? "Dock" : "Dock \(docks.count + 1)")
        let dock = DockDef(name: n, edge: e, items: [])
        ConfigStore.shared.update { $0.docks.append(dock) }
        return dock.id
    }

    private static var freeEdge: DockEdge? {
        let used = Set(ConfigStore.shared.settings.docks.map(\.edge))
        return [DockEdge.left, .right, .bottom, .top].first { !used.contains($0) }
    }

    /// Copies a dock right after the original, on a free edge when there is one. Returns the copy's id.
    static func duplicateDock(_ id: UUID) -> UUID? {
        SettingsModel.shared.flush()
        guard var d = ConfigStore.shared.settings.docks.first(where: { $0.id == id }) else { return nil }
        d.id = UUID()
        d.name = L("\(d.name) kopyası", "\(d.name) copy")
        d.edge = freeEdge ?? d.edge
        for i in d.items.indices { d.items[i].id = UUID() }
        ConfigStore.shared.update { s in
            let i = s.docks.firstIndex { $0.id == id } ?? s.docks.count - 1
            s.docks.insert(d, at: i + 1)
        }
        return d.id
    }

    static func addShelf(to dockID: UUID) {
        ConfigStore.shared.updateDock(dockID) { d in
            guard !d.items.contains(where: { $0.kind == .shelf }) else { return }
            d.items.append(DockItem(kind: .shelf))
        }
    }

    static func addSeparator(to dockID: UUID) {
        ConfigStore.shared.updateDock(dockID) { d in d.items.append(DockItem(kind: .separator)) }
    }

    /// Open panel for files, folders and apps (multiple).
    static func chooseAndAdd(to dockID: UUID, attachedTo window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = L("Ekle", "Add")
        panel.message = L("Dock'a eklenecek klasörleri, dosyaları veya uygulamaları seç.",
                          "Choose folders, files or apps to add to the dock.")
        let done: (NSApplication.ModalResponse) -> Void = { r in
            if r == .OK { add(panel.urls, to: dockID) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    /// Brings Rıhtım forward (it is an accessory app) unless a quiet test run asked not to.
    static func activate() {
        if ProcessInfo.processInfo.environment["RIHTIM_QUIET"] == "1" { return }
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Finder desktop icons (`CreateDesktop`). Files stay on the Desktop; only Finder stops drawing them.
enum DesktopIcons {
    static func commands(hidden: Bool) -> [[String]] {
        [["/usr/bin/defaults", "write", "com.apple.finder", "CreateDesktop", "-bool", hidden ? "false" : "true"],
         ["/usr/bin/killall", "Finder"]]
    }

    /// Asks first, then applies. `completion(true)` when the setting was changed.
    static func confirmAndApply(hidden: Bool, window: NSWindow?, autoConfirm: Bool = false, completion: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.icon = AppIcon.image(size: 64)
        if hidden {
            alert.messageText = L("Masaüstü simgeleri gizlensin mi?", "Hide desktop icons?")
            alert.informativeText = L("Dosyaların masaüstünde kalır; yalnızca simgeleri görünmez olur. Finder kısa bir süre yeniden başlar, açık Finder pencereleri yeniden açılır.",
                                      "Your files stay on the Desktop; only their icons are hidden. Finder restarts briefly and open Finder windows reopen.")
            alert.addButton(withTitle: L("Gizle", "Hide"))
        } else {
            alert.messageText = L("Masaüstü simgeleri geri gelsin mi?", "Show desktop icons again?")
            alert.informativeText = L("Finder kısa bir süre yeniden başlar, açık Finder pencereleri yeniden açılır.",
                                      "Finder restarts briefly and open Finder windows reopen.")
            alert.addButton(withTitle: L("Göster", "Show"))
        }
        alert.addButton(withTitle: L("Vazgeç", "Cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { r in
            guard r == .alertFirstButtonReturn else { completion(false); return }
            let ok = apply(hidden: hidden)
            if ok { ConfigStore.shared.update { $0.hideDesktopIcons = hidden } }
            completion(ok)
        }
        if autoConfirm { finish(.alertFirstButtonReturn); return }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    /// Runs the commands (or logs them in a dry run). Returns false if `defaults` failed.
    @discardableResult
    static func apply(hidden: Bool) -> Bool {
        let cmds = commands(hidden: hidden)
        if UIActions.isDryRun {
            for c in cmds { UIActions.dryRunLog(c.joined(separator: " ")) }
            return true
        }
        for (i, c) in cmds.enumerated() {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: c[0])
            p.arguments = Array(c.dropFirst())
            do {
                try p.run()
                p.waitUntilExit()
                if i == 0 && p.terminationStatus != 0 { return false }
            } catch {
                NSLog("Rıhtım: \(c.joined(separator: " ")) failed: \(error)")
                if i == 0 { return false }
            }
        }
        return true
    }
}

/// Login item via SMAppService.mainApp. Ad-hoc signed copies may be refused by macOS;
/// the message is shown to the user as-is.
enum LaunchAtLogin {
    struct State { var on: Bool; var message: String?; var needsApproval: Bool = false }

    static var current: State {
        if UIActions.isDryRun {
            return State(on: ConfigStore.shared.settings.launchAtLogin,
                         message: L("Test modu: giriş öğesi kaydedilmez.", "Test mode: no login item is registered."))
        }
        switch SMAppService.mainApp.status {
        case .enabled: return State(on: true, message: nil)
        case .requiresApproval:
            return State(on: true, message: L("Onay bekliyor: Sistem Ayarları › Genel › Giriş Öğeleri.",
                                             "Waiting for approval: System Settings › General › Login Items."), needsApproval: true)
        case .notFound:
            return State(on: false, message: ConfigStore.shared.settings.launchAtLogin
                         ? L("macOS uygulamayı bulamadı. Rıhtım'ı Uygulamalar klasörüne taşıyıp yeniden dene.",
                             "macOS couldn't find the app. Move Rıhtım to Applications and try again.") : nil)
        default: return State(on: false, message: nil)
        }
    }

    /// Returns an error message to show, or nil on success.
    static func set(_ on: Bool) -> String? {
        ConfigStore.shared.update { $0.launchAtLogin = on }
        if UIActions.isDryRun {
            UIActions.dryRunLog("SMAppService.mainApp.\(on ? "register" : "unregister")()")
            return nil
        }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return L("macOS izin vermedi: ", "macOS refused: ") + error.localizedDescription
        }
    }
}
