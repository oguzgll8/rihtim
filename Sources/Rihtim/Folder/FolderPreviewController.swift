import AppKit

/// OWNER: Folder agent (C). The grid popover showing a folder's contents next to the dock.
final class FolderPreviewController {
    static let shared = FolderPreviewController()

    /// `anchor` = the dock icon's frame in screen coordinates; `edge` = the dock's edge,
    /// so the grid opens on the inner side of the dock.
    func show(item: DockItem, anchor: NSRect, edge: DockEdge, screen: NSScreen) {}
    func close() {}
    var isOpen: Bool { false }
    /// The item currently shown (to toggle on second click).
    var currentItemID: UUID? { nil }
    /// Called when the grid closes (dock may resume auto-hide).
    var onClose: (() -> Void)?
}
