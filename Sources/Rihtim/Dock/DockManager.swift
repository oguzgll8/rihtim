import AppKit

/// OWNER: Dock agent (B). Creates one controller per enabled DockDef, rebuilds on
/// `.rihtimSettingsChanged`, handles screens / sleep / fullscreen, global hot keys.
final class DockManager {
    static let shared = DockManager()

    func start() {}
    /// ⌥⌘D: slide every dock in (or out if all are visible).
    func toggleAll() {}
    /// Keep docks visible (debug / screenshots).
    func pinVisibleForDebug() {}
    /// Called by FolderPreview/Search/Shelf while their panel is open so the dock stays put.
    func holdOpen(_ hold: Bool) {}
}
