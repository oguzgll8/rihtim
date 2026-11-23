import AppKit

/// OWNER: Music agent. Now-playing widget (mediaremote-adapter stream + send; fallback: Spotify/Music
/// distributed notifications, read-only).
enum MusicWidgets {
    static func make(_ item: DockItem) -> DockWidget? {
        item.widget?.type == .music ? MusicWidget() : nil
    }
}

/// Dock cell for the now-playing widget.
///
/// Listening: the service runs while the widget is active, and also while it is inactive because
/// it offers a `peekView` (the dock shows it at the edge while hidden, so it must learn when music
/// starts). The adapter stream is event-driven, so this costs no CPU while nothing changes.
/// Animations run only while playing and on screen; the player's clock only while it is open.
final class MusicWidget: DockWidget {
    private let cell = MusicCellView(frame: NSRect(x: 0, y: 0, width: 52, height: 52))
    private let peek = MusicPeekView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
    private var observer: UUID?
    private var holding = false
    private var lastPlaying: Bool?
    private var lastLabel = ""

    var onChange: (() -> Void)?

    init() {
        observer = NowPlayingService.shared.observe { [weak self] in self?.refresh() }
        hold(true)
        refresh()
    }

    private var service: NowPlayingService { .shared }

    private func hold(_ on: Bool) {
        guard on != holding else { return }
        holding = on
        on ? service.retain() : service.release()
    }

    // MARK: DockWidget

    var view: NSView { cell }

    var label: String {
        guard let i = service.info else {
            return service.mode == .starting ? L("Müzik", "Music") : L("Çalan yok", "Nothing playing")
        }
        return i.title
    }

    /// Only while something plays (a paused song shouldn't sit at the screen edge).
    var peekView: NSView? { service.info?.playing == true ? peek : nil }

    func click(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        MusicPlayerController.shared.toggle(anchor: anchor, edge: edge, screen: screen)
    }

    func menuItems() -> [NSMenuItem] {
        let info = service.info
        let enabled = service.controlsAvailable && info != nil
        let tip = service.controlsAvailable ? nil : L("Bu macOS sürümünde kontroller kullanılamıyor.",
                                                      "Controls aren't available on this macOS version.")
        let playing = info?.playing == true
        var items: [NSMenuItem] = [
            MusicMenuAction.item(playing ? L("Duraklat", "Pause") : L("Oynat", "Play"),
                                 symbol: playing ? "pause.fill" : "play.fill", enabled: enabled, tip: tip) {
                NowPlayingService.shared.send(.togglePlayPause)
            },
            MusicMenuAction.item(L("Sonraki", "Next"), symbol: "forward.fill", enabled: enabled, tip: tip) {
                NowPlayingService.shared.send(.next)
            },
            MusicMenuAction.item(L("Önceki", "Previous"), symbol: "backward.fill", enabled: enabled, tip: tip) {
                NowPlayingService.shared.send(.previous)
            },
        ]
        let title = info?.sourceName.map { L("\($0) uygulamasını aç", "Open \($0)") } ?? L("Kaynağı aç", "Open Source App")
        items.append(MusicMenuAction.item(title, symbol: "arrow.up.forward.app", enabled: info?.sourceAppURL != nil, tip: nil) {
            NowPlayingService.shared.openSource()
        })
        return items
    }

    func setActive(_ active: Bool) {
        // Only the cell animation follows this; listening continues while hidden (see above).
        cell.active = active
    }

    func teardown() {
        if let observer { service.removeObserver(observer) }
        observer = nil
        hold(false)
        cell.active = false
    }

    deinit { teardown() }

    private func refresh() {
        let info = service.info
        cell.show(info)
        peek.show(info)
        let l = label, playing = info?.playing
        if l != lastLabel || playing != lastPlaying {
            lastLabel = l
            lastPlaying = playing
            onChange?()
        }
    }
}

/// Closure-backed menu item target (validates itself, so it works whatever the menu's autoenabling).
final class MusicMenuAction: NSObject, NSMenuItemValidation {
    private let block: () -> Void
    private let enabled: Bool
    init(_ block: @escaping () -> Void, enabled: Bool) { self.block = block; self.enabled = enabled }
    @objc func run() { block() }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { enabled }

    static func item(_ title: String, symbol: String, enabled: Bool, tip: String?, _ block: @escaping () -> Void) -> NSMenuItem {
        let target = MusicMenuAction(block, enabled: enabled)
        let item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: "")
        item.target = target
        item.representedObject = target   // keeps the target alive with the item
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.isEnabled = enabled
        item.toolTip = tip
        return item
    }
}
