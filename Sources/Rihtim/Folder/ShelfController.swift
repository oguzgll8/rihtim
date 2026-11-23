import AppKit

/// OWNER: Folder agent (C). Temporary holding area: drop files in, drag them out later.
final class ShelfController {
    static let shared = ShelfController()
    func show(anchor: NSRect, edge: DockEdge, screen: NSScreen) {}
    func close() {}
    var isOpen: Bool { false }
    /// Files dropped on the shelf's dock icon.
    func add(_ urls: [URL]) {}
    var count: Int { ConfigStore.shared.settings.shelfPaths.count }
}
