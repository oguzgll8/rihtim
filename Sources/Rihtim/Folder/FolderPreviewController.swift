import AppKit

/// OWNER: Folder agent (C). The grid popover showing a folder's contents next to the dock.
///
/// Opens on the inner side of the dock edge, never takes the keyboard until you click into it,
/// navigates into subfolders (back button + breadcrumb), filters as you type, grid/list, sort,
/// Quick Look, multi-select, drag out/in, live refresh while open.
final class FolderPreviewController: NSObject, FileGridViewDelegate, NSSearchFieldDelegate, NSWindowDelegate {
    static let shared = FolderPreviewController()

    /// Called when the grid closes (dock may resume auto-hide).
    var onClose: (() -> Void)?
    var isOpen: Bool { panel.isVisible && rootItem != nil }
    /// The item currently shown (to toggle on second click).
    var currentItemID: UUID? { isOpen ? rootItem?.id : nil }
    /// Folder currently displayed (root or a subfolder).
    var currentURL: URL? { stack.last }

    private let panel = RihtimPanel()
    private let grid = FileGridView()
    private let monitor = OutsideClickMonitor()
    private var watcher: DirectoryWatcher?
    private var holding = false

    private var rootItem: DockItem?
    private var stack: [URL] = []
    private var anchor = NSRect.zero
    private var edge: DockEdge = .left
    private var screen: NSScreen?
    /// Contents of the current folder, in `sortOrder`.
    private var allEntries: [FileEntry] = []
    private var loadGeneration = 0
    private var reloadToken = 0
    private var loading = false
    /// From this many entries on, listing and sorting happen off the main thread.
    private static let bigFolder = 300
    private var missingFolder = false

    // Remembered per folder for this session.
    private var sortByPath: [String: SortOrder] = [:]
    private var modeByPath: [String: GridMode] = [:]
    private var lastMode: GridMode = .grid

    // Header
    private let backButton = NSButton()
    private let folderIcon = NSImageView()
    private let crumbs = NSStackView()
    private let countLabel = NSTextField(labelWithString: "")
    private let sortButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let modeControl = NSSegmentedControl()
    private let finderButton = NSButton()
    private let searchField = NSSearchField()
    private let listHeader = ListHeaderView()
    private var listHeaderHeight: NSLayoutConstraint!

    private static let headerHeight: CGFloat = 46
    private static let searchHeight: CGFloat = 34

    override init() {
        super.init()
        buildUI()
        #if DEV
        FolderDebugHooks.installIfNeeded()
        #endif
    }

    // MARK: - Public API

    /// `anchor` = the dock icon's frame in screen coordinates; `edge` = the dock's edge,
    /// so the grid opens on the inner side of the dock.
    func show(item: DockItem, anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        monitor.bump()
        ShelfController.shared.close()
        let wasOpen = isOpen
        rootItem = item
        self.anchor = anchor
        self.edge = edge
        self.screen = screen
        searchField.stringValue = ""
        refreshTexts()
        stack = item.url.map { [$0] } ?? []
        load(resize: true, keepTop: false)
        if !wasOpen {
            panel.animateIn(from: edge)
            startMonitoring()
        }
        panel.makeFirstResponder(grid.collectionView)
        setHold(true)
    }

    /// Opened from a dock with the keyboard: the grid takes the keys.
    func takeKeyboard() { panel.makeKey() }

    func close() {
        guard rootItem != nil || panel.isVisible else { return }
        monitor.stop()
        watcher?.stop()
        watcher = nil
        QuickLookController.shared.close()
        rootItem = nil
        loadGeneration += 1
        panel.animateOut { [weak self] in
            guard let self, self.rootItem == nil else { return }
            self.grid.set(entries: [], keepSelection: false)
            self.allEntries = []
        }
        setHold(false)
        onClose?()
    }

    // MARK: - Navigation

    func navigate(into url: URL) {
        monitor.bump()
        stack.append(url)
        searchField.stringValue = ""
        load(resize: true, keepTop: true)
    }

    @objc func goBack() {
        guard stack.count > 1 else { return }
        monitor.bump()
        let left = stack.removeLast()
        searchField.stringValue = ""
        load(resize: true, keepTop: true, select: left)
    }

    private func go(toDepth depth: Int) {
        guard depth < stack.count - 1 else { return }
        monitor.bump()
        let left = stack[depth + 1]
        stack = Array(stack.prefix(depth + 1))
        searchField.stringValue = ""
        load(resize: true, keepTop: true, select: left)
    }

    // MARK: - Loading

    private var sortOrder: SortOrder {
        get { currentURL.flatMap { sortByPath[$0.path] } ?? SortOrder() }
        set { if let u = currentURL { sortByPath[u.path] = newValue } }
    }

    private var mode: GridMode {
        get { currentURL.flatMap { modeByPath[$0.path] } ?? lastMode }
        set { if let u = currentURL { modeByPath[u.path] = newValue }; lastMode = newValue }
    }

    private func load(resize: Bool, keepTop: Bool, select: URL? = nil) {
        loadGeneration += 1
        let gen = loadGeneration
        watcher?.stop()
        watcher = nil
        guard let url = currentURL else {
            missingFolder = true
            apply([], resize: resize, keepTop: keepTop, select: nil)
            return
        }
        grid.setMode(mode)
        updateHeader()
        // Small folders load synchronously (no flash); big ones and network folders off the main thread.
        let remote = Volumes.isRemote(url.path)
        let count = remote ? 0 : (try? FileManager.default.contentsOfDirectory(atPath: url.path).count) ?? -1
        if count < 0 {
            loading = false
            missingFolder = true
            apply([], resize: resize, keepTop: keepTop, select: nil)
            return
        }
        missingFolder = false
        let order = sortOrder
        let finish: ([FileEntry]?) -> Void = { [weak self] entries in
            guard let self, gen == self.loadGeneration else { return }
            self.loading = false
            self.missingFolder = entries == nil
            self.apply(entries ?? [], resize: resize, keepTop: keepTop, select: select)
            if entries != nil { self.watch(url) }
            if order != self.sortOrder { self.reloadLive() }
        }
        loading = remote || count >= Self.bigFolder
        if loading {
            apply([], resize: remote && resize, keepTop: keepTop, select: nil)
            DispatchQueue.global(qos: .userInitiated).async {
                let e = FileListing.load(url, sortedBy: order)
                DispatchQueue.main.async { finish(e) }
            }
        } else {
            finish(FileListing.load(url, sortedBy: order))
        }
    }

    private func reloadLive() {
        guard let url = currentURL, isOpen, !loading else { return }
        let gen = loadGeneration, order = sortOrder
        reloadToken += 1
        let token = reloadToken
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let e = FileListing.load(url, sortedBy: order)
            DispatchQueue.main.async {
                guard let self, gen == self.loadGeneration, token == self.reloadToken else { return }
                guard let e else { self.missingFolder = true; self.applyFilter(); return }
                self.allEntries = e
                self.applyFilter()
            }
        }
    }

    private func watch(_ url: URL) {
        watcher = DirectoryWatcher(url: url) { [weak self] in self?.reloadLive() }
    }

    private func apply(_ entries: [FileEntry], resize: Bool, keepTop: Bool, select: URL?) {
        allEntries = entries
        applyFilter(keepSelection: false)
        if let select, let i = grid.entries.firstIndex(where: { $0.url == select }) { grid.select(indices: [i]) }
        if resize { layoutPanel(keepTop: keepTop, itemCount: grid.entries.count) }
    }

    private func applyFilter(keepSelection: Bool = true) {
        let filtered = FileListing.filter(allEntries, query: searchField.stringValue)
        grid.emptyText = loading ? L("Yükleniyor…", "Loading…")
            : missingFolder ? L("Klasör bulunamadı", "Folder not found")
            : (searchField.stringValue.isEmpty ? L("Bu klasör boş", "This folder is empty") : L("Sonuç yok", "No results"))
        grid.emptySymbol = missingFolder ? "questionmark.folder" : (searchField.stringValue.isEmpty ? "folder" : "magnifyingglass")
        grid.set(entries: filtered, keepSelection: keepSelection)
        updateCount()
    }

    // MARK: - Layout

    private func layoutPanel(keepTop: Bool, itemCount n: Int) {
        guard let screen else { return }
        let vf = screen.visibleFrame
        let chrome = Self.headerHeight + Self.searchHeight + 1 + (mode == .list ? 22 : 0)
        let maxH = min(vf.height - 40, 680)
        var size: NSSize
        switch mode {
        case .grid:
            let cols = min(6, max(4, Int(ceil(Double(max(n, 1)).squareRoot()))))
            let rows = max(1, Int(ceil(Double(max(n, 1)) / Double(cols))))
            let w = CGFloat(cols) * FileGridView.gridItemSize.width + FileGridView.inset * 2
            let contentH = n == 0 ? 150 : CGFloat(rows) * (FileGridView.gridItemSize.height + 2) + FileGridView.inset * 2
            size = NSSize(width: max(w, 440), height: min(maxH, chrome + contentH))
        case .list:
            let contentH = n == 0 ? 150 : CGFloat(n) * FileGridView.listRowHeight + 12
            size = NSSize(width: 560, height: min(maxH, max(chrome + contentH, 220)))
        }
        let top: CGFloat? = (keepTop && panel.isVisible && edge.isVertical) ? panel.frame.maxY : nil
        let f = PanelPlacement.frame(size: size, anchor: anchor, edge: edge, screen: screen, keepTop: top)
        panel.setFrame(f, display: true, animate: false)
    }

    // MARK: - UI

    private func buildUI() {
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        let root = panel.installThemedBackground()

        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: L("Geri", "Back"))
        backButton.bezelStyle = .accessoryBarAction
        backButton.isBordered = false
        backButton.target = self
        backButton.action = #selector(goBack)
        backButton.setContentHuggingPriority(.required, for: .horizontal)

        folderIcon.imageScaling = .scaleProportionallyUpOrDown
        folderIcon.translatesAutoresizingMaskIntoConstraints = false
        folderIcon.widthAnchor.constraint(equalToConstant: 26).isActive = true
        folderIcon.heightAnchor.constraint(equalToConstant: 26).isActive = true

        crumbs.orientation = .horizontal
        crumbs.spacing = 2
        crumbs.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        let titles = NSStackView(views: [crumbs, countLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 0
        titles.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titles.setHuggingPriority(.required, for: .vertical)
        crumbs.setHuggingPriority(.required, for: .vertical)

        sortButton.bezelStyle = .accessoryBarAction
        sortButton.isBordered = false
        (sortButton.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow

        modeControl.segmentCount = 2
        modeControl.setImage(NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: L("Simgeler", "Icons")), forSegment: 0)
        modeControl.setImage(NSImage(systemSymbolName: "list.bullet", accessibilityDescription: L("Liste", "List")), forSegment: 1)
        modeControl.trackingMode = .selectOne
        modeControl.segmentStyle = .separated
        modeControl.controlSize = .small
        modeControl.target = self
        modeControl.action = #selector(modeChanged)

        finderButton.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        finderButton.imagePosition = .imageLeading
        finderButton.bezelStyle = .push
        finderButton.controlSize = .small
        finderButton.font = .systemFont(ofSize: 11)
        finderButton.target = self
        finderButton.action = #selector(openInFinder)

        let header = NSStackView(views: [backButton, folderIcon, titles, NSView(), sortButton, modeControl, finderButton])
        header.orientation = .horizontal
        header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        header.setHuggingPriority(.defaultLow, for: .horizontal)
        header.setCustomSpacing(4, after: backButton)

        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.focusRingType = .none
        searchField.controlSize = .regular
        searchField.translatesAutoresizingMaskIntoConstraints = false
        let searchRow = NSView()
        searchRow.addSubview(searchField)

        let sep = NSBox()
        sep.boxType = .separator

        buildListHeader()

        grid.delegate = self
        [header, searchRow, sep, listHeader, grid].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }
        listHeaderHeight = listHeader.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            searchRow.topAnchor.constraint(equalTo: header.bottomAnchor),
            searchRow.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            searchRow.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            searchRow.heightAnchor.constraint(equalToConstant: Self.searchHeight),
            searchField.leadingAnchor.constraint(equalTo: searchRow.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: searchRow.trailingAnchor, constant: -12),
            searchField.topAnchor.constraint(equalTo: searchRow.topAnchor),
            sep.topAnchor.constraint(equalTo: searchRow.bottomAnchor),
            sep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            listHeader.topAnchor.constraint(equalTo: sep.bottomAnchor),
            listHeader.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            listHeader.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            listHeaderHeight,
            grid.topAnchor.constraint(equalTo: listHeader.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        panel.initialFirstResponder = grid.collectionView
    }

    private var listHeaderButtons: [SortKey: NSButton] = [:]

    /// Strings follow the language setting without a restart.
    private func refreshTexts() {
        backButton.toolTip = L("Geri", "Back")
        sortButton.toolTip = L("Sırala", "Sort")
        modeControl.setToolTip(L("Simgeler", "Icons"), forSegment: 0)
        modeControl.setToolTip(L("Liste", "List"), forSegment: 1)
        finderButton.title = L("Finder'da aç", "Open in Finder")
        searchField.placeholderString = L("Bu klasörde ara", "Search this folder")
    }

    private func buildListHeader() {
        for key in [SortKey.name, .modified, .size] {
            let b = NSButton(title: key.title, target: self, action: #selector(listHeaderClicked(_:)))
            b.isBordered = false
            b.tag = SortKey.allCases.firstIndex(of: key)!
            b.alignment = key == .size ? .right : .left
            listHeaderButtons[key] = b
        }
        listHeader.name = listHeaderButtons[.name]!
        listHeader.date = listHeaderButtons[.modified]!
        listHeader.size = listHeaderButtons[.size]!
    }

    private func updateHeader() {
        let url = currentURL
        backButton.isHidden = stack.count <= 1
        let remote = url.map { Volumes.isRemote($0.path) } ?? false
        folderIcon.image = url.flatMap { remote ? nil : NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .folder)

        // Breadcrumb: root › … › current (the last one bold, others clickable).
        crumbs.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let names: [String] = stack.enumerated().map { i, u in
            if i == 0, let rootItem { return rootItem.displayName }
            return remote ? u.lastPathComponent : FileManager.default.displayName(atPath: u.path)
        }
        let showFrom = max(0, names.count - 3)
        if names.isEmpty { crumbs.addArrangedSubview(crumbLabel(rootItem?.displayName ?? "", depth: -1, current: true)) }
        for (i, n) in names.enumerated() where i == 0 || i >= showFrom {
            if i > 0 {
                if i == showFrom && showFrom > 1 { crumbs.addArrangedSubview(separatorLabel("› …")) }
                crumbs.addArrangedSubview(separatorLabel("›"))
            }
            let v = crumbLabel(n, depth: i, current: i == names.count - 1)
            v.setContentCompressionResistancePriority(i == names.count - 1 ? .defaultLow : .defaultLow + 10, for: .horizontal)
            crumbs.addArrangedSubview(v)
        }

        let m = mode
        modeControl.selectedSegment = m == .grid ? 0 : 1
        listHeader.isHidden = m != .list
        listHeaderHeight.constant = m == .list ? 22 : 0
        rebuildSortMenu()
    }

    private func crumbLabel(_ text: String, depth: Int, current: Bool) -> NSView {
        if current {
            let l = NSTextField(labelWithString: text)
            l.font = .systemFont(ofSize: 13, weight: .semibold)
            l.textColor = .labelColor
            l.lineBreakMode = .byTruncatingMiddle
            l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return l
        }
        let b = NSButton(title: "", target: self, action: #selector(crumbClicked(_:)))
        b.isBordered = false
        b.tag = depth
        b.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor])
        b.lineBreakMode = .byTruncatingMiddle
        b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        b.toolTip = L("Buraya dön", "Go back here")
        return b
    }

    private func separatorLabel(_ s: String) -> NSView {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: 13)
        l.textColor = .tertiaryLabelColor
        return l
    }

    private func updateCount() {
        let total = allEntries.count, shown = grid.entries.count
        countLabel.stringValue = loading ? "" : missingFolder ? L("Bulunamadı", "Not found")
            : (shown == total ? Formatters.itemCount(total) : "\(shown) / " + Formatters.itemCount(total))
    }

    private func rebuildSortMenu() {
        let menu = NSMenu()
        let title = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        title.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: L("Sırala", "Sort"))
        menu.addItem(title) // pull-down: first item is the button face
        let header = NSMenuItem(title: L("Sıralama ölçütü", "Sort By"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let order = sortOrder
        for (i, key) in SortKey.allCases.enumerated() {
            let it = NSMenuItem(title: key.title, action: #selector(sortChosen(_:)), keyEquivalent: "")
            it.target = self
            it.tag = i
            it.state = order.key == key ? .on : .off
            if order.key == key {
                it.image = NSImage(systemSymbolName: order.ascending ? "chevron.up" : "chevron.down", accessibilityDescription: nil)
            }
            menu.addItem(it)
        }
        sortButton.menu = menu
        for (key, b) in listHeaderButtons {
            let active = key == order.key
            let arrow = active ? (order.ascending ? " ▴" : " ▾") : ""
            b.attributedTitle = NSAttributedString(string: key.title + arrow, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: active ? .semibold : .medium),
                .foregroundColor: active ? NSColor.labelColor : NSColor.secondaryLabelColor])
        }
    }

    // MARK: - Actions

    @objc private func sortChosen(_ sender: NSMenuItem) {
        setSort(SortKey.allCases[sender.tag])
    }

    @objc private func listHeaderClicked(_ sender: NSButton) {
        setSort(SortKey.allCases[sender.tag])
    }

    /// Choosing the active key again flips the direction.
    func setSort(_ key: SortKey) {
        var o = sortOrder
        if o.key == key { o.ascending.toggle() } else { o = SortOrder(key: key, ascending: key.defaultAscending) }
        sortOrder = o
        rebuildSortMenu()
        guard allEntries.count < Self.bigFolder else { reloadLive(); return }
        allEntries = FileListing.sorted(allEntries, by: o)
        applyFilter()
    }

    @objc private func modeChanged() { setMode(modeControl.selectedSegment == 0 ? .grid : .list) }

    func setMode(_ m: GridMode) {
        mode = m
        grid.setMode(m)
        updateHeader()
        layoutPanel(keepTop: true, itemCount: grid.entries.count)
    }

    func setFilter(_ q: String) {
        searchField.stringValue = q
        applyFilter()
    }

    @objc private func openInFinder() {
        guard let u = currentURL else { return }
        NSWorkspace.shared.open(u)
        close()
    }

    @objc private func crumbClicked(_ sender: NSButton) {
        if sender.tag >= 0 { go(toDepth: sender.tag) }
    }

    #if DEV
    func selectForTest(_ indices: [Int]) { grid.select(indices: indices) }
    func quickLookForTest() { grid.toggleQuickLook() }
    var visibleEntryNames: [String] { grid.entries.map(\.name) }
    var panelWindowNumber: Int { panel.windowNumber }
    #endif

    // MARK: - Monitoring / hold

    private func startMonitoring() {
        monitor.start(owns: { [weak self] w in w === self?.panel }, onOutside: { [weak self] in self?.close() })
    }

    private func setHold(_ on: Bool) {
        guard on != holding else { return }
        holding = on
        DockManager.shared.holdOpen(on)
    }

    func windowDidBecomeKey(_ notification: Notification) { grid.refreshLook() }
    func windowDidResignKey(_ notification: Notification) { grid.refreshLook() }

    // MARK: - FileGridViewDelegate

    func grid(_ grid: FileGridView, activate entries: [FileEntry], alternate: Bool) {
        if entries.count == 1, let e = entries.first, e.isFolder {
            if alternate {
                NSWorkspace.shared.open(e.url) // ⌥-click: open the subfolder in Finder
                close()
            } else {
                navigate(into: e.url)
            }
            return
        }
        for e in entries where !e.missing { FileOps.open(e.url) }
        close()
    }

    func grid(_ grid: FileGridView, menuFor entries: [FileEntry]) -> NSMenu? {
        if entries.isEmpty {
            let m = NSMenu()
            m.addItem(DockMenuItem(L("Finder'da aç", "Open in Finder"), symbol: "folder") { [weak self] in self?.openInFinder() })
            return m
        }
        return FileContextMenu.make(for: entries, target: self, extra: [])
    }

    func grid(_ grid: FileGridView, operationFor urls: [URL], onto: FileEntry?, copy: Bool) -> NSDragOperation {
        guard let folder = onto?.url ?? currentURL else { return [] }
        return FileOps.proposedOperation(urls, onto: folder, copy: copy)
    }

    func grid(_ grid: FileGridView, acceptDrop urls: [URL], onto: FileEntry?, copy: Bool) -> Bool {
        guard let folder = onto?.url ?? currentURL else { return false }
        let ok = FileOps.drop(urls, onto: folder, copy: copy)
        if ok { reloadLive() }
        return ok
    }

    func grid(_ grid: FileGridView, delete entries: [FileEntry]) {
        FileOps.trash(entries.filter { !$0.missing }.map(\.url)) { [weak self] _ in self?.reloadLive() }
    }

    func gridCancel(_ grid: FileGridView) { close() }

    func grid(_ grid: FileGridView, dragEnded entries: [FileEntry], operation: NSDragOperation) {
        reloadLive()
    }

    // MARK: - Search field

    func controlTextDidChange(_ obj: Notification) { applyFilter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)):
            grid.moveSelection(by: grid.mode == .grid && !grid.selectedEntries.isEmpty ? grid.columnsInGrid : 1)
        case #selector(NSResponder.moveUp(_:)):
            grid.moveSelection(by: grid.mode == .grid ? -grid.columnsInGrid : -1)
        case #selector(NSResponder.insertNewline(_:)):
            let sel = grid.selectedEntries
            if sel.isEmpty, let first = grid.entries.first {
                self.grid(grid, activate: [first], alternate: false)
            } else {
                self.grid(grid, activate: sel, alternate: NSEvent.modifierFlags.contains(.option))
            }
        case #selector(NSResponder.cancelOperation(_:)):
            if searchField.stringValue.isEmpty { close() } else { setFilter("") }
        default:
            return false
        }
        return true
    }
}

extension FolderPreviewController: FileContextMenuTarget {
    func contextOpen(_ entries: [FileEntry]) { grid(grid, activate: entries, alternate: false) }
    func contextQuickLook(_ entries: [FileEntry]) { grid.toggleQuickLook() }
    func contextTrash(_ entries: [FileEntry]) { grid(grid, delete: entries) }
    func contextDidOpenExternally() { close() }
}

/// Column titles laid out with the same math as `ListCellItem` so they line up exactly.
final class ListHeaderView: NSView {
    var name = NSButton() { didSet { oldValue.removeFromSuperview(); addSubview(name) } }
    var date = NSButton() { didSet { oldValue.removeFromSuperview(); addSubview(date) } }
    var size = NSButton() { didSet { oldValue.removeFromSuperview(); addSubview(size) } }

    override func layout() {
        super.layout()
        // The list's section inset is 6 pt; cells place icon at 8, name at 32.
        let inset: CGFloat = 6, h = bounds.height, th: CGFloat = 16, y = (h - th) / 2
        let w = bounds.width - inset * 2
        size.frame = NSRect(x: inset + w - 8 - ListCellItem.sizeWidth, y: y, width: ListCellItem.sizeWidth, height: th)
        date.frame = NSRect(x: size.frame.minX - 12 - ListCellItem.dateWidth, y: y, width: ListCellItem.dateWidth, height: th)
        name.frame = NSRect(x: inset + 32, y: y, width: max(40, date.frame.minX - 12 - inset - 32), height: th)
    }
}

