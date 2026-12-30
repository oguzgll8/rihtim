import Foundation

/// The RIHTIM_* variables of test runs. A release ignores them: another program could start the app with them
/// and have it write where only Sidepier is allowed to.
func testEnv(_ key: String) -> String? {
    #if DEV
    return ProcessInfo.processInfo.environment[key]
    #else
    return nil
    #endif
}

/// Single source of truth for settings. Mutate with `ConfigStore.shared.update { $0.x = y }`.
/// Saves to JSON (debounced) and posts `.rihtimSettingsChanged`.
/// Config dir: $RIHTIM_CONFIG_DIR if set (isolated test runs), else ~/Library/Application Support/Rihtim.
final class ConfigStore {
    static let shared = ConfigStore()

    private(set) var settings = AppSettings()
    private var saveWork: DispatchWorkItem?
    /// A second copy of the app quits before loading: it must not write its empty settings over the real ones.
    private var loaded = false

    let directory: URL = {
        if let custom = testEnv("RIHTIM_CONFIG_DIR"), !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Rihtim", isDirectory: true)
    }()

    var fileURL: URL { directory.appendingPathComponent("config.json") }

    func load() {
        loaded = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            settings = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: fileURL)).sanitized()
        } catch {
            // Keep an unreadable file instead of silently overwriting it (moving works without read permission).
            let name = URL(fileURLWithPath: "config.broken-\(Int(Date().timeIntervalSince1970)).json")
            let bad = FileOps.uniqueDestination(for: name, in: directory)
            try? FileManager.default.moveItem(at: fileURL, to: bad)
            NSLog("Sidepier: config unreadable, kept it as \(bad.path): \(error)")
        }
    }

    func update(_ change: (inout AppSettings) -> Void) {
        // Mutate a copy: code inside `change` may read `ConfigStore.shared.settings` (e.g. L() reads the
        // language). Passing `&settings` directly makes that a Swift exclusivity violation → crash.
        var next = settings
        change(&next)
        settings = next
        scheduleSave()
        NotificationCenter.default.post(name: .rihtimSettingsChanged, object: nil)
    }

    func updateDock(_ id: UUID, _ change: (inout DockDef) -> Void) {
        update { s in
            if let i = s.docks.firstIndex(where: { $0.id == id }) { change(&s.docks[i]) }
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        guard loaded else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(settings) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
