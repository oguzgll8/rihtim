import Foundation

/// OWNER: Folder agent (C). Reads ~/Desktop for folders to put in the dock (files are never moved).
enum DesktopImport {
    static var desktopURL: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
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
}
