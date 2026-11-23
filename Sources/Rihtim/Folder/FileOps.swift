import AppKit

/// OWNER: Folder agent (C). Moving/copying dropped files, opening items.
enum FileOps {
    /// Files dropped on a folder item. Default move (same volume) / copy (other volume); `copy` forces copy (⌥).
    @discardableResult
    static func drop(_ urls: [URL], onto folder: URL, copy: Bool) -> Bool { false }

    /// Click on an app/file item.
    static func open(_ item: DockItem) {
        if let u = item.url { NSWorkspace.shared.open(u) }
    }
}
