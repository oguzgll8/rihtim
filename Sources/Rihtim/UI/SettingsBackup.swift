import AppKit
import Security
import UniformTypeIdentifiers

/// "Ayarları dışa / içe aktar": the whole `AppSettings` as one pretty JSON file.
/// Importing first copies the current config.json next to it (config.backup-<zaman>.json).
enum SettingsBackup {
    enum Failure: Error { case unreadable, notRihtim, backupFailed(String) }

    static func exportData(_ s: AppSettings = ConfigStore.shared.settings) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(s)
    }

    /// Only files that look like Rıhtım settings (an object with a `docks` list): every field
    /// decodes with a default, so `{}` would otherwise "succeed" and wipe the docks.
    static func decode(_ data: Data) -> Result<AppSettings, Failure> {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return .failure(.unreadable) }
        guard let dict = obj as? [String: Any], dict["docks"] is [Any] else { return .failure(.notRihtim) }
        guard let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return .failure(.notRihtim) }
        return .success(s.sanitized())
    }

    /// Copies the current config to config.backup-<zaman>.json next to it.
    static func backUp() -> Result<URL, Failure> {
        let store = ConfigStore.shared
        SettingsModel.shared.flush()
        store.saveNow()
        let stamp: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmmss"
            return f.string(from: Date())
        }()
        var backup = store.directory.appendingPathComponent("config.backup-\(stamp).json")
        var n = 2
        while FileManager.default.fileExists(atPath: backup.path) {
            backup = store.directory.appendingPathComponent("config.backup-\(stamp)-\(n).json")
            n += 1
        }
        do {
            try FileManager.default.copyItem(at: store.fileURL, to: backup)
        } catch {
            return .failure(.backupFailed(error.localizedDescription))
        }
        return .success(backup)
    }

    /// Backs up the current config, then makes `change`. Nothing changes when the backup fails.
    @discardableResult
    static func commit(_ change: (inout AppSettings) -> Void) -> Result<URL, Failure> {
        let result = backUp()
        if case .success = result {
            ConfigStore.shared.update(change)
            ConfigStore.shared.saveNow()
        }
        return result
    }

    /// Backs up the current config, then applies `imported`. Returns the backup file.
    /// Keeps what mirrors the real system state (desktop icons, login item) and the first-run flag.
    @discardableResult
    static func apply(_ imported: AppSettings) -> Result<URL, Failure> {
        SettingsModel.shared.flush()
        let current = ConfigStore.shared.settings
        var next = imported
        next.firstRunDone = true
        next.hideDesktopIcons = current.hideDesktopIcons
        next.launchAtLogin = current.launchAtLogin
        return commit { $0 = next }
    }

    // MARK: automatic backups

    struct AutoBackup: Identifiable {
        let url: URL
        let date: Date
        let docks: Int
        let items: Int
        var id: String { url.lastPathComponent }
    }

    /// Readable config.backup-*.json files, newest first (at most `limit`).
    static func automaticBackups(limit: Int = 10) -> [AutoBackup] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: ConfigStore.shared.directory.path)) ?? []
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let prefix = "config.backup-"
        return names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }
            .sorted { $0.dropLast(5) > $1.dropLast(5) }
            .prefix(limit)
            .compactMap { name in
                let url = ConfigStore.shared.directory.appendingPathComponent(name)
                guard let date = f.date(from: String(name.dropFirst(prefix.count).prefix(15))),
                      let data = try? Data(contentsOf: url), case .success(let s) = decode(data) else { return nil }
                return AutoBackup(url: url, date: date, docks: s.docks.count, items: s.docks.reduce(0) { $0 + $1.items.count })
            }
    }

    static func restore(_ b: AutoBackup, window: NSWindow?) {
        let when = BackupSettingsView.date(b.date)
        confirm(L("\(when) yedeğine dönülsün mü?", "Go back to the backup from \(when)?"),
                L("Dock'ların, profillerin ve ayarların o andaki hâline döner. Dosyalarına dokunulmaz. Şu anki ayarların önce yedeklenir.",
                  "Your docks, profiles and settings return to how they were then. Your files aren't touched. Your current settings are backed up first."),
                button: L("Geri yükle", "Restore"), window: window) { _ in
            importFile(b.url, ownBackup: true, window: window)
        }
    }

    // MARK: reset

    /// Settings that go back to their defaults together. Docks, profiles, the shelf, the language, the
    /// login item and hidden desktop icons are never part of it.
    enum Part: CaseIterable {
        case general, appearance, shortcuts, desktop

        fileprivate var fields: [Field] {
            switch self {
            case .general: return [Field(\.revealDelay), Field(\.hideDelay), Field(\.motionSpeed), Field(\.showBadges)]
            case .appearance: return [Field(\.appearance), Field(\.background), Field(\.showLabels), Field(\.magnification)]
            case .shortcuts: return [Field(\.toggleHotKey), Field(\.searchHotKey), Field(\.profileHotKey), Field(\.hotKeyAutoHideAfter)]
            case .desktop: return [Field(\.moveDesktopDrops)]
            }
        }

        func isDefault(_ s: AppSettings) -> Bool {
            let d = AppSettings()
            return fields.allSatisfy { $0.same(s, d) }
        }

        func reset(_ s: inout AppSettings) {
            let d = AppSettings()
            for f in fields { f.copy(&s, d) }
        }
    }

    fileprivate struct Field {
        let same: (AppSettings, AppSettings) -> Bool
        let copy: (inout AppSettings, AppSettings) -> Void
        init<T: Equatable>(_ kp: WritableKeyPath<AppSettings, T>) {
            same = { $0[keyPath: kp] == $1[keyPath: kp] }
            copy = { $0[keyPath: kp] = $1[keyPath: kp] }
        }
    }

    static func reset(_ part: Part, window: NSWindow?) {
        confirm(L("Bu bölüm varsayılana dönsün mü?", "Reset this section to defaults?"),
                L("Dock'larına dokunulmaz. Şu anki ayarların önce yedeklenir.", "Your docks aren't touched. Your current settings are backed up first."),
                button: L("Sıfırla", "Reset"), window: window) { _ in
            report(commit { part.reset(&$0) }, window: window)
        }
    }

    static func resetAll(window: NSWindow?) {
        confirm(L("Tüm ayarlar varsayılana dönsün mü?", "Reset all settings to defaults?"),
                L("Dock'ların, onlara özel görünümler ve profillerin kalır. Şu anki ayarların önce yedeklenir.",
                  "Your docks, their own looks and your profiles stay. Your current settings are backed up first."),
                button: L("Sıfırla", "Reset"),
                option: L("Dock'ları ve profilleri de sıfırla (dosyalar silinmez)", "Also reset docks and profiles (files aren't deleted)"),
                window: window) { withDocks in
            report(commitResetAll(withDocks: withDocks), window: window)
        }
    }

    static func commitResetAll(withDocks: Bool) -> Result<URL, Failure> {
        let fresh = DockDef(name: L("Masaüstü", "Desktop"), edge: .left, items: [DockItem(kind: .shelf)])
        return commit { s in
            for part in Part.allCases { part.reset(&s) }
            if withDocks {
                s.docks = [fresh]
                s.profiles = []
                s.activeProfileID = nil
            }
        }
    }

    /// Only failures need a word; a successful change is visible.
    static func report(_ result: Result<URL, Failure>, window: NSWindow?) {
        guard case .failure(let f) = result else { return }
        var detail = ""
        if case .backupFailed(let msg) = f { detail = msg }
        alert(L("Ayarlar değişmedi", "Nothing was changed"),
              L("Önce şu anki ayarlar yedeklenemedi. ", "Your current settings couldn't be backed up first. ") + detail, window: window)
    }

    /// `done(checkbox)` runs only when confirmed.
    static func confirm(_ title: String, _ text: String, button: String, option: String? = nil, window: NSWindow?, done: @escaping (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: button)
        a.addButton(withTitle: L("Vazgeç", "Cancel"))
        if let option {
            a.showsSuppressionButton = true
            a.suppressionButton?.title = option
        }
        let finish: (NSApplication.ModalResponse) -> Void = { r in
            guard r == .alertFirstButtonReturn else { return }
            let checked = a.suppressionButton?.state == .on
            // Let this sheet close before the work shows another one.
            DispatchQueue.main.async { done(checked) }
        }
        if let window { a.beginSheetModal(for: window, completionHandler: finish) } else { finish(a.runModal()) }
    }

    // MARK: panels

    static func exportWithPanel(window: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        let day: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: Date())
        }()
        panel.nameFieldStringValue = L("Rıhtım ayarları \(day).json", "Rihtim settings \(day).json")
        panel.message = L("Dock'ların, eklentilerin ve görünüm ayarların tek bir dosyaya kaydedilir.",
                          "Your docks, widgets and appearance settings are saved in one file.")
        panel.prompt = L("Dışa aktar", "Export")
        let done: (NSApplication.ModalResponse) -> Void = { r in
            guard r == .OK, let url = panel.url else { return }
            do {
                try exportData().write(to: url, options: .atomic)
            } catch {
                alert(L("Ayarlar kaydedilemedi", "Couldn't save the settings"), error.localizedDescription, window: window)
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    static func importWithPanel(window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = L("Daha önce dışa aktardığın Rıhtım ayar dosyasını seç. Şu anki ayarların önce yedeklenir.",
                          "Choose a Rıhtım settings file you exported. Your current settings are backed up first.")
        panel.prompt = L("İçe aktar", "Import")
        let done: (NSApplication.ModalResponse) -> Void = { r in
            guard r == .OK, let url = panel.url else { return }
            // Let the open panel's sheet finish closing before another sheet.
            DispatchQueue.main.async { importFile(url, window: window) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    static func importFile(_ url: URL, ownBackup: Bool = false, window: NSWindow?) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size < 20_000_000, let data = try? Data(contentsOf: url) else {
            alert(L("Dosya açılamadı", "Couldn't open the file"),
                  L("Dosya okunamadı. Taşınmış, silinmiş ya da çok büyük olabilir.", "The file couldn't be read. It may have been moved, deleted or be too large."),
                  window: window)
            return
        }
        switch decode(data) {
        case .failure:
            alert(L("Bu bir Rıhtım ayar dosyası değil", "This isn't a Rıhtım settings file"),
                  L("Ayarların değişmedi. “Ayarları dışa aktar…” ile kaydettiğin .json dosyasını seç.",
                    "Nothing was changed. Choose a .json file you saved with “Export Settings…”."),
                  window: window)
        case .success(let imported):
            switch apply(ownBackup ? imported : imported.withoutVolumeBookmarks()) {
            case .success(let backup):
                alert(L("Ayarlar içe aktarıldı", "Settings imported"),
                      L("Önceki ayarların şuraya yedeklendi: \(backup.lastPathComponent)",
                        "Your previous settings were backed up to: \(backup.lastPathComponent)"),
                      window: window, style: .informational, reveal: backup)
            case .failure(let f):
                var detail = ""
                if case .backupFailed(let msg) = f { detail = msg }
                alert(L("Ayarlar içe aktarılmadı", "Settings not imported"),
                      L("Önce şu anki ayarlar yedeklenemedi, bu yüzden hiçbir şey değişmedi. ", "Your current settings couldn't be backed up first, so nothing was changed. ") + detail,
                      window: window)
            }
        }
    }

    private static func alert(_ title: String, _ text: String, window: NSWindow?,
                              style: NSAlert.Style = .warning, reveal: URL? = nil) {
        let a = NSAlert()
        a.alertStyle = style
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: L("Tamam", "OK"))
        if reveal != nil { a.addButton(withTitle: L("Finder'da göster", "Show in Finder")) }
        let done: (NSApplication.ModalResponse) -> Void = { r in
            if r == .alertSecondButtonReturn, let reveal { NSWorkspace.shared.activateFileViewerSelecting([reveal]) }
        }
        if let window { a.beginSheetModal(for: window, completionHandler: done) } else { done(a.runModal()) }
    }
}

/// Slider ranges, also used to repair imported files.
enum SettingsRange {
    static let revealDelay = 0.0...1.0
    static let hideDelay = 0.0...3.0
    static let iconSize = 32.0...96.0
    static let cornerRadius = 0.0...Double(Theme.maxCornerRadius)
}

extension AppSettings {
    /// Resolving a bookmark can mount the server or disk image it names, without a click. A file from
    /// elsewhere must not decide that, so its items on other volumes keep only their path.
    func withoutVolumeBookmarks() -> AppSettings {
        func item(_ i: DockItem) -> DockItem {
            var i = i
            if i.path.hasPrefix("/Volumes/") || Volumes.isRemote(i.path) { i.bookmark = nil }
            i.children = i.children?.map(item)
            return i
        }
        func clean(_ docks: [DockDef]) -> [DockDef] { docks.map { var d = $0; d.items = d.items.map(item); return d } }
        var s = self
        s.docks = clean(docks)
        s.profiles = profiles.map { var p = $0; p.docks = clean(p.docks); return p }
        return s
    }

    /// A settings file from elsewhere can hold anything: values out of range are pulled back in and
    /// parts that make no sense are dropped, so the app always starts from something it can draw.
    func sanitized() -> AppSettings {
        func clamp(_ v: Double, _ r: ClosedRange<Double>) -> Double { min(max(v, r.lowerBound), r.upperBound) }

        /// A global shortcut without a modifier would swallow that key in every app.
        func hotKey(_ h: HotKeyDef?) -> HotKeyDef? {
            guard var h, h.keyCode < 128 else { return nil }
            h.modifiers &= HotKeyFormat.cmd | HotKeyFormat.option | HotKeyFormat.control | HotKeyFormat.shift
            let real = h.modifiers & ~HotKeyFormat.shift != 0
            return real || HotKeyFormat.functionKeys.contains(Int(h.keyCode)) ? h : nil
        }

        func item(_ i: DockItem) -> DockItem? {
            var i = i
            switch i.kind {
            case .widget:
                guard var w = i.widget else { return nil }
                if let u = w.options["url"] { w.options["url"] = WidgetActions.normalizedLink(u) }
                if let m = w.options["minutes"] { w.options["minutes"] = Int(m).map { String(min(max($0, 1), 180)) } }
                if let b = w.options["break"] { w.options["break"] = Int(b).map { String(min(max($0, 0), 60)) } }
                i.widget = w
            case .group:
                i.children = (i.children ?? []).filter { !$0.kind.isVirtual }.map { c in var c = c; c.children = nil; return c }
            default:
                i.children = nil
            }
            return i
        }

        func clean(_ docks: [DockDef]) -> [DockDef] {
            var dockIDs = Set<UUID>(), itemIDs = Set<UUID>()
            return docks.map { d in
                var d = d
                if !dockIDs.insert(d.id).inserted { d.id = UUID() }
                d.name = String(d.name.prefix(100))
                d.iconSize = clamp(d.iconSize, SettingsRange.iconSize)
                d.position = clamp(d.position, 0...1)
                d.style.opacity = d.style.opacity.map { clamp($0, 0...1) }
                d.style.cornerRadius = d.style.cornerRadius.map { clamp($0, SettingsRange.cornerRadius) }
                if Theme.color(hex: d.style.tint) == nil { d.style.tint = nil }
                d.items = d.items.compactMap(item).map { i in
                    var i = i
                    if !itemIDs.insert(i.id).inserted { i.id = UUID() }
                    return i
                }
                return d
            }
        }

        var s = self
        s.revealDelay = clamp(revealDelay, SettingsRange.revealDelay)
        s.hideDelay = clamp(hideDelay, SettingsRange.hideDelay)
        s.hotKeyAutoHideAfter = clamp(hotKeyAutoHideAfter, 0...60)
        s.toggleHotKey = hotKey(toggleHotKey)
        s.searchHotKey = hotKey(searchHotKey)
        s.profileHotKey = hotKey(profileHotKey)
        s.docks = clean(docks)
        var profileIDs = Set<UUID>()
        s.profiles = profiles.map { p in
            var p = p
            if !profileIDs.insert(p.id).inserted { p.id = UUID() }
            p.name = String(p.name.prefix(100))
            p.docks = clean(p.docks)
            return p
        }
        if s.profiles.isEmpty {
            s.activeProfileID = nil
        } else if !s.profiles.contains(where: { $0.id == s.activeProfileID }) {
            // Without an active profile, switching would lose the live docks.
            let p = DockProfile(name: L("Şu anki", "Current"), docks: s.docks)
            s.profiles.append(p)
            s.activeProfileID = p.id
        }
        return s
    }
}

/// How this copy of the app is signed (About tab hint).
enum SigningInfo {
    /// true for ad-hoc (or unsigned) builds: macOS then forgets permissions after every update.
    static let isAdHoc: Bool = {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var info: CFDictionary?
        let status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        if status == errSecCSUnsigned { return true }
        guard status == errSecSuccess, let dict = info as? [String: Any] else { return false }
        if let flags = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value {
            return flags & SecCodeSignatureFlags.adhoc.rawValue != 0
        }
        return dict[kSecCodeInfoCertificates as String] == nil
    }()
}
