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
        return .success(s)
    }

    /// Backs up the current config, then applies `imported`. Returns the backup file.
    /// Keeps what mirrors the real system state (desktop icons, login item) and the first-run flag.
    @discardableResult
    static func apply(_ imported: AppSettings) -> Result<URL, Failure> {
        let store = ConfigStore.shared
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
        let current = store.settings
        var next = imported
        next.firstRunDone = true
        next.hideDesktopIcons = current.hideDesktopIcons
        next.launchAtLogin = current.launchAtLogin
        store.update { $0 = next }
        store.saveNow()
        return .success(backup)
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

    static func importFile(_ url: URL, window: NSWindow?) {
        guard let data = try? Data(contentsOf: url) else {
            alert(L("Dosya açılamadı", "Couldn't open the file"),
                  L("Dosya okunamadı. Başka bir yerde mi, yoksa silinmiş mi?", "The file couldn't be read. Has it been moved or deleted?"),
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
            switch apply(imported) {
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
