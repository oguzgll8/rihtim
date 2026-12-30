import AppKit

/// Temporary holding area: drop files in, drag them out later.
///
/// The shelf holds REFERENCES (`settings.shelfPaths`): adding never moves a file, "Rafı temizle"
/// only forgets them. Missing files are shown dimmed. Dragging an item out lets the destination
/// decide move/copy; if the file was moved away, its reference is dropped. Never steals focus.
///
/// The window stays open over other apps until the user closes it (✕, Esc, or the dock icon again), so files
/// can be collected from several places. The dock hides as usual meanwhile; drag the header to move it.
final class ShelfController: NSObject, FileGridViewDelegate, NSWindowDelegate {
    static let shared = ShelfController()

    private let panel = RihtimPanel()
    private let grid = FileGridView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let clearButton = NSButton()
    private let shareButton = NSButton()
    private let trayIcon = NSImageView()
    private let closeButton = NSButton()
    /// The user put the window somewhere: it no longer follows the dock icon.
    private var moved = false
    private var shown = false
    private var anchor = NSRect.zero
    private var edge: DockEdge = .left
    private var screen: NSScreen?
    private var settingsObserver: NSObjectProtocol?
    private var reloadToken = 0

    var isOpen: Bool { shown && panel.isVisible }
    var count: Int { ConfigStore.shared.settings.shelfPaths.count }

    override init() {
        super.init()
        buildUI()
        #if DEV
        FolderDebugHooks.installIfNeeded()
        #endif
    }

    func show(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        if FolderPreviewController.shared.isOpen { FolderPreviewController.shared.close() }
        self.anchor = anchor
        self.edge = edge
        self.screen = screen
        let wasOpen = isOpen
        shown = true
        moved = false
        refreshTexts()
        reload()
        layoutPanel()
        if !wasOpen {
            panel.animateIn(from: edge)
            settingsObserver = NotificationCenter.default.addObserver(forName: .rihtimSettingsChanged, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isOpen else { return }
                self.panel.appearance = Theme.appearance
                self.refreshTexts()
                let paths = ConfigStore.shared.settings.shelfPaths
                if paths != self.grid.entries.map(\.url.path) { self.reload() }
            }
        }
        panel.makeFirstResponder(grid.collectionView)
    }

    /// Opened from a dock with the keyboard: the grid takes the keys.
    func takeKeyboard() { panel.makeKey() }

    @objc func close() {
        guard shown else { return }
        shown = false
        QuickLookController.shared.close()
        if let o = settingsObserver { NotificationCenter.default.removeObserver(o) }
        settingsObserver = nil
        panel.animateOut {}
    }

    /// Files dropped on the shelf's dock icon (or into the shelf panel). Duplicates are ignored.
    func add(_ urls: [URL]) {
        var paths = ConfigStore.shared.settings.shelfPaths
        var seen = Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        var added = 0
        for u in urls where u.isFileURL {
            let p = u.standardizedFileURL.path
            if seen.insert(p).inserted { paths.append(p); added += 1 }
        }
        guard added > 0 else { return }
        ConfigStore.shared.update { $0.shelfPaths = paths }
        if isOpen { reload(); layoutPanel() }
    }

    func remove(_ urls: [URL]) {
        let drop = Set(urls.map { $0.standardizedFileURL.path })
        let paths = ConfigStore.shared.settings.shelfPaths.filter { !drop.contains(URL(fileURLWithPath: $0).standardizedFileURL.path) }
        ConfigStore.shared.update { $0.shelfPaths = paths }
        if isOpen { reload() }
    }

    /// "Rafı temizle": forgets every reference; the files themselves stay where they are.
    @objc func clearAll() {
        ConfigStore.shared.update { $0.shelfPaths = [] }
        if isOpen { reload() }
    }

    #if DEV
    var panelWindowNumber: Int { panel.windowNumber }
    func markMovedForTest() { moved = true }
    #endif

    // MARK: - UI

    private func reload() {
        let urls = ConfigStore.shared.settings.shelfPaths.map { URL(fileURLWithPath: $0) }
        reloadToken += 1
        guard urls.contains(where: { Volumes.isRemote($0.path) }) else { apply(urls.map(FileEntry.make)); return }
        // A server that is gone can block for minutes: never look there on the main thread.
        let token = reloadToken
        if grid.entries.isEmpty { apply([]) }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let entries = urls.map(FileEntry.make)
            DispatchQueue.main.async {
                guard let self, self.shown, token == self.reloadToken else { return }
                self.apply(entries)
                self.layoutPanel()
            }
        }
    }

    private func apply(_ entries: [FileEntry]) {
        grid.set(entries: entries)
        let n = entries.count
        let missing = entries.filter(\.missing).count
        countLabel.stringValue = Formatters.itemCount(n) + (missing > 0 ? " · " + L("\(missing) bulunamadı", "\(missing) missing") : "")
        clearButton.isEnabled = n > 0
        shareButton.isEnabled = n > missing
    }

    private func layoutPanel() {
        guard let screen = (moved ? panel.screen : nil) ?? screen else { return }
        let n = grid.entries.count
        let cols = min(6, max(3, n))
        let rows = max(1, Int(ceil(Double(max(n, 1)) / Double(cols))))
        let w = max(CGFloat(cols) * FileGridView.gridItemSize.width + FileGridView.inset * 2, 340)
        let contentH = n == 0 ? 140 : CGFloat(rows) * (FileGridView.gridItemSize.height + 2) + FileGridView.inset * 2
        let h = min(screen.visibleFrame.height - 40, 560, 46 + 1 + contentH)
        if moved {
            let vf = screen.visibleFrame, f = panel.frame
            panel.setFrame(NSRect(x: max(vf.minX, min(f.minX, vf.maxX - w)), y: max(vf.minY, min(f.maxY, vf.maxY) - h),
                                  width: w, height: h), display: true)
            return
        }
        let top: CGFloat? = (panel.isVisible && edge.isVertical) ? panel.frame.maxY : nil
        panel.setFrame(PanelPlacement.frame(size: NSSize(width: w, height: h), anchor: anchor, edge: edge, screen: screen, keepTop: top),
                       display: true)
    }

    private func refreshTexts() {
        titleLabel.stringValue = L("Raf", "Shelf")
        clearButton.title = L("Rafı temizle", "Clear Shelf")
        clearButton.toolTip = L("Yalnızca raftaki bağlantıları kaldırır; dosyalar yerinde kalır.",
                                "Only forgets the shelf's references; the files stay where they are.")
        grid.emptyText = L("Raf boş — dosyaları buraya sürükle", "The shelf is empty — drag files here")
        closeButton.toolTip = L("Kapat", "Close")
        closeButton.setAccessibilityLabel(L("Rafı kapat", "Close Shelf"))
        shareButton.toolTip = L("Paylaş (seçilenleri ya da hepsini)", "Share (selected items or all)")
    }

    private func buildUI() {
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        panel.level = .floating   // over other apps' windows, under the dock and menus
        panel.isMovable = true
        let root = panel.installThemedBackground()

        trayIcon.image = NSImage(systemSymbolName: "tray.full", accessibilityDescription: nil)
        trayIcon.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        trayIcon.contentTintColor = .secondaryLabelColor
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        let titles = NSStackView(views: [titleLabel, countLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 0

        clearButton.bezelStyle = .push
        clearButton.controlSize = .small
        clearButton.font = .systemFont(ofSize: 11)
        clearButton.target = self
        clearButton.action = #selector(clearAll)

        shareButton.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: L("Paylaş", "Share"))
        shareButton.bezelStyle = .push
        shareButton.controlSize = .small
        shareButton.imagePosition = .imageOnly
        shareButton.target = self
        shareButton.action = #selector(shareFromButton)

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        closeButton.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.target = self
        closeButton.action = #selector(close)

        let header = DragHeader(views: [closeButton, trayIcon, titles, NSView(), shareButton, clearButton])
        header.onDrag = { [weak self] in self?.moved = true }
        header.orientation = .horizontal
        header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 12)

        let sep = NSBox()
        sep.boxType = .separator

        grid.delegate = self
        grid.plainDeleteKey = true
        grid.emptySymbol = "tray"
        [header, sep, grid].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; root.addSubview($0) }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 46),
            sep.topAnchor.constraint(equalTo: header.bottomAnchor),
            sep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            grid.topAnchor.constraint(equalTo: sep.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
    }

    func windowDidBecomeKey(_ notification: Notification) { grid.refreshLook() }
    func windowDidResignKey(_ notification: Notification) { grid.refreshLook() }

    // MARK: - FileGridViewDelegate

    func grid(_ grid: FileGridView, activate entries: [FileEntry], alternate: Bool) {
        let live = entries.filter { !$0.missing }
        guard !live.isEmpty else { NSSound.beep(); return }
        live.forEach { FileOps.open($0.url) } // folders open in Finder
    }

    func grid(_ grid: FileGridView, menuFor entries: [FileEntry]) -> NSMenu? {
        guard !entries.isEmpty else {
            let m = NSMenu()
            let all = grid.entries.filter { !$0.missing }.map(\.url)
            shareMenuItems(for: all, allItems: true).forEach(m.addItem)
            m.addItem(.separator())
            m.addItem(DockMenuItem(L("Rafı temizle", "Clear Shelf"), enabled: count > 0) { [weak self] in self?.clearAll() })
            return m
        }
        let remove = DockMenuItem(L("Raftan kaldır", "Remove from Shelf")) { [weak self] in self?.remove(entries.map(\.url)) }
        let urls = entries.filter { !$0.missing }.map(\.url)
        return FileContextMenu.make(for: entries, target: self, extra: shareMenuItems(for: urls, allItems: false) + [remove],
                                    includeTrash: false)
    }

    func grid(_ grid: FileGridView, operationFor urls: [URL], onto: FileEntry?, copy: Bool) -> NSDragOperation {
        // Our own items dragged around inside the shelf: nothing to do.
        let mine = Set(grid.entries.map(\.url.standardizedFileURL.path))
        return urls.allSatisfy({ mine.contains($0.standardizedFileURL.path) }) ? [] : .generic
    }

    func grid(_ grid: FileGridView, acceptDrop urls: [URL], onto: FileEntry?, copy: Bool) -> Bool {
        add(urls)
        return true
    }

    /// ⌫ on the shelf removes references (never trashes the file).
    func grid(_ grid: FileGridView, delete entries: [FileEntry]) { remove(entries.map(\.url)) }

    func gridCancel(_ grid: FileGridView) { close() }

    func grid(_ grid: FileGridView, dragEnded entries: [FileEntry], operation: NSDragOperation) {
        // Moved away by the destination (e.g. Finder on the same volume) → forget it.
        let gone = entries.filter { !FileOps.exists($0.url) }.map(\.url)
        if !gone.isEmpty { remove(gone) }
    }
}

// MARK: - Sharing

extension ShelfController {
    /// Selected items, or every item when nothing is selected (missing files are skipped).
    private var shareURLs: [URL] {
        let sel = grid.selectedEntries.filter { !$0.missing }
        return (sel.isEmpty ? grid.entries.filter { !$0.missing } : sel).map(\.url)
    }

    @objc private func shareFromButton() { showSharePicker(shareURLs) }

    func showSharePicker(_ urls: [URL]) {
        guard !urls.isEmpty else { NSSound.beep(); return }
        let picker = NSSharingServicePicker(items: urls)
        picker.show(relativeTo: shareButton.bounds, of: shareButton, preferredEdge: .minY)
    }

    func sendViaAirDrop(_ urls: [URL]) {
        guard let airDrop = NSSharingService(named: .sendViaAirDrop), airDrop.canPerform(withItems: urls) else { NSSound.beep(); return }
        airDrop.perform(withItems: urls)
    }

    /// "Paylaş…" and "AirDrop ile gönder" for a context menu.
    func shareMenuItems(for urls: [URL], allItems: Bool) -> [NSMenuItem] {
        let share = DockMenuItem(allItems ? L("Tümünü paylaş…", "Share All…") : L("Paylaş…", "Share…"), symbol: "square.and.arrow.up",
                                 enabled: !urls.isEmpty) { [weak self] in
            // After the context menu closes, so the picker can anchor to the header button.
            DispatchQueue.main.async { self?.showSharePicker(urls) }
        }
        let canAirDrop = !urls.isEmpty && (NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: urls) ?? false)
        let icon = NSSharingService(named: .sendViaAirDrop)?.image.copy() as? NSImage
        icon?.size = NSSize(width: 16, height: 16)
        let airDrop = DockMenuItem(allItems ? L("Tümünü AirDrop ile gönder", "Send All via AirDrop") : L("AirDrop ile gönder", "Send via AirDrop"),
                                   enabled: canAirDrop) { [weak self] in self?.sendViaAirDrop(urls) }
        airDrop.image = icon
        return [share, airDrop]
    }
}

extension ShelfController: FileContextMenuTarget {
    func contextOpen(_ entries: [FileEntry]) { grid(grid, activate: entries, alternate: false) }
    func contextQuickLook(_ entries: [FileEntry]) { grid.toggleQuickLook() }
    func contextTrash(_ entries: [FileEntry]) { remove(entries.map(\.url)) }
    func contextDidOpenExternally() {}
}

/// The top of the shelf: dragging it moves the window.
private final class DragHeader: NSStackView {
    var onDrag: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        onDrag?()
        window?.performDrag(with: event)
    }
}
