import Foundation

/// OWNER: Folder agent (C). Reads ~/Desktop for folders to put in the dock (files are never moved).
enum DesktopImport {
    static var desktopURL: URL {
        if let t = DesktopTidy.testDir("RIHTIM_TEST_DESKTOP") { return t }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    /// Folders on the Desktop (not apps/packages, not hidden), sorted by name like Finder.
    static func desktopFolderItems() -> [DockItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey]
        guard let urls = try? fm.contentsOfDirectory(at: desktopURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        return urls.filter { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return v?.isDirectory == true && v?.isPackage != true
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        .map { DockItem(kind: .folder, url: $0) }
    }

    /// Appends the Desktop folders that dock doesn't have yet (compared by resolved path),
    /// before its separator/shelf if it has them. Returns how many were added.
    @discardableResult
    static func importDesktopFolders(into dockID: UUID) -> Int {
        guard let dock = ConfigStore.shared.settings.docks.first(where: { $0.id == dockID }) else { return 0 }
        let have = Set(dock.items.compactMap { $0.url.map(resolvedPath) })
        let new = desktopFolderItems().filter { item in
            guard let u = item.url else { return false }
            return !have.contains(resolvedPath(u))
        }
        guard !new.isEmpty else { return 0 }
        ConfigStore.shared.updateDock(dockID) { d in
            // Keep a trailing "separator + shelf" group at the end.
            var insertAt = d.items.count
            while insertAt > 0, [.separator, .shelf].contains(d.items[insertAt - 1].kind) { insertAt -= 1 }
            d.items.insert(contentsOf: new, at: insertAt)
        }
        return new.count
    }

    private static func resolvedPath(_ u: URL) -> String {
        u.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
