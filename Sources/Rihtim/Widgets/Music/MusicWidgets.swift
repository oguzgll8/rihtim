import AppKit

/// OWNER: Music agent. Now-playing widget (mediaremote-adapter stream + send; fallback: Spotify/Music
/// distributed notifications, read-only).
enum MusicWidgets {
    static func make(_ item: DockItem) -> DockWidget? { nil }
}
