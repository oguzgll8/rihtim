import AppKit
import Quartz

/// OWNER: Folder agent (C). ⌥⌘F: type to find files in every dock folder.
///
/// Spotlight-like panel near the top-center of the main screen. Searches file and folder names
/// (recursively) inside every `.folder` item of every dock with NSMetadataQuery (Spotlight index),
/// falling back to a time-limited FileManager walk when Spotlight returns nothing.
/// Keys: type to search · ↓↑ select (moves focus to the list) · ↵ open · ⌘↵ show in Finder ·
/// Space (in the list) / ⌘Y Quick Look · Esc close. Closes when it loses focus.
final class SearchController: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = SearchController()

    private let panel = RihtimPanel(size: NSSize(width: 680, height: 56))
    private let field = NSTextField()
    private let table = SearchResultsTableView()
    private let scroll = NSScrollView()
    private let footer = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let engine = FolderSearchEngine()
    private var results: [SearchResult] = []
    private var debounce: DispatchWorkItem?
    private var searching = false
    private var topY: CGFloat = 0
    private var screenFrame = NSRect.zero
    private var holding = false

    private static let width: CGFloat = 680
    private static let fieldHeight: CGFloat = 56
    private static let rowHeight: CGFloat = 46
    private static let footerHeight: CGFloat = 28

    var isOpen: Bool { panel.isVisible && holding }

    override init() {
        super.init()
        buildUI()
        #if DEV
        FolderDebugHooks.installIfNeeded()
        #endif
    }

    func show() {
        if isOpen && holding { panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(field); return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        screenFrame = screen.visibleFrame
        topY = screenFrame.maxY - screenFrame.height * 0.16
        field.stringValue = ""
        field.placeholderString = L("Dock klasörlerinde ara", "Search your dock folders")
        results = []
        table.reloadData()
        resize()
        panel.animateIn(from: nil)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        setHold(true)
    }

    /// Keeps the docks in place while the search panel is up (balanced with close()).
    private func setHold(_ on: Bool) {
        guard on != holding else { return }
        holding = on
        DockManager.shared.holdOpen(on)
    }

    func close() {
        guard panel.isVisible || holding else { return }
        debounce?.cancel()
        engine.cancel()
        QuickLookController.shared.close()
        panel.animateOut {}
        setHold(false)
    }

    #if DEV
    /// Runs a query as if typed.
    func setQuery(_ q: String) {
        field.stringValue = q
        queryChanged()
    }
    var panelWindowNumber: Int { panel.windowNumber }
    var isKey: Bool { panel.isKeyWindow }
    var resultPaths: [String] { results.map(\.url.path) }
    #endif

    // MARK: - Scopes

    /// Every folder item of every dock (nested duplicates removed).
    static func scopes() -> [URL] {
        let urls = ConfigStore.shared.settings.docks.flatMap(\.items)
            .filter { $0.kind == .folder && $0.exists }
            .compactMap { $0.url?.standardizedFileURL }
            .sorted { $0.path.count < $1.path.count }
        var out: [URL] = []
        for u in urls where !out.contains(where: { u.path == $0.path || u.path.hasPrefix($0.path + "/") }) {
            out.append(u)
        }
        return out
    }

    // MARK: - Query

    private func queryChanged() {
        debounce?.cancel()
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            engine.cancel()
            results = []
            searching = false
            table.reloadData()
            resize()
            return
        }
        let w = DispatchWorkItem { [weak self] in self?.run(q) }
        debounce = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    private func run(_ q: String) {
        let scopes = Self.scopes()
        guard !scopes.isEmpty else {
            results = []
            statusLabel.stringValue = L("Dock'larda klasör yok", "No folders in your docks")
            resize()
            return
        }
        searching = true
        spinner.startAnimation(nil)
        engine.search(q, scopes: scopes) { [weak self] res, finished in
            guard let self else { return }
            self.results = res
            if finished { self.searching = false; self.spinner.stopAnimation(nil) }
            self.table.reloadData()
            if !res.isEmpty { self.table.selectRowIndexes([0], byExtendingSelection: false) }
            self.statusLabel.stringValue = self.searching ? L("Aranıyor…", "Searching…") : L("Sonuç yok", "No results")
            self.resize()
            QuickLookController.shared.update(self.selectedURLs)
        }
    }

    // MARK: - Layout

    private func resize() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        var h = Self.fieldHeight
        if !q.isEmpty {
            let rows = results.isEmpty ? 1 : min(results.count, 8)
            h += 1 + CGFloat(rows) * Self.rowHeight + 22 + Self.footerHeight
        }
        scroll.isHidden = q.isEmpty || results.isEmpty
        statusLabel.isHidden = q.isEmpty || !results.isEmpty
        footer.isHidden = q.isEmpty
        let f = NSRect(x: screenFrame.midX - Self.width / 2, y: topY - h, width: Self.width, height: h)
        panel.setFrame(f.integral, display: true)
        footer.stringValue = results.isEmpty ? ""
            : (results.count >= FolderSearchEngine.limit ? "\(FolderSearchEngine.limit)+ " : "\(results.count) ")
              + L("sonuç   ·   ↵ aç   ⌘↵ Finder'da göster   ␣ hızlı bakış   esc kapat",
                  "results   ·   ↵ open   ⌘↵ show in Finder   ␣ Quick Look   esc close")
    }

    private func buildUI() {
        panel.delegate = self
        panel.becomesKeyOnlyIfNeeded = false
        panel.onCancel = { [weak self] in self?.close() }
        let root = panel.installThemedBackground()

        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        glass.symbolConfiguration = .init(pointSize: 20, weight: .regular)
        glass.contentTintColor = .secondaryLabelColor

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 22, weight: .light)
        field.placeholderString = L("Dock klasörlerinde ara", "Search your dock folders")
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        field.cell?.lineBreakMode = .byTruncatingTail

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let top = NSStackView(views: [glass, field, spinner])
        top.orientation = .horizontal
        top.spacing = 10
        top.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)

        let sep = NSBox()
        sep.boxType = .separator

        let col = NSTableColumn(identifier: .init("r"))
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.style = .inset
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.owner = self
        table.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: false)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .tertiaryLabelColor
        footer.lineBreakMode = .byTruncatingTail

        [top, sep, scroll, statusLabel, footer].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; root.addSubview($0) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: root.topAnchor),
            top.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            top.heightAnchor.constraint(equalToConstant: Self.fieldHeight),
            sep.topAnchor.constraint(equalTo: top.bottomAnchor),
            sep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 5),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -5),
            statusLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            statusLabel.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: 18),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: Self.footerHeight),
        ])
    }

    // MARK: - Actions

    var selectedURLs: [URL] {
        table.selectedRowIndexes.compactMap { $0 < results.count ? results[$0].url : nil }
    }

    @objc private func rowClicked() {
        let r = table.clickedRow
        guard r >= 0, r < results.count else { return }
        table.selectRowIndexes([r], byExtendingSelection: false)
        openSelected(reveal: NSEvent.modifierFlags.contains(.command))
    }

    func openSelected(reveal: Bool) {
        var urls = selectedURLs
        if urls.isEmpty, let first = results.first { urls = [first.url] }
        guard !urls.isEmpty else { NSSound.beep(); return }
        close()
        if reveal {
            FileOps.revealInFinder(urls)
        } else {
            urls.forEach { FileOps.open($0) }
        }
    }

    func toggleQuickLook() {
        let urls = selectedURLs
        guard !urls.isEmpty else { NSSound.beep(); return }
        QuickLookController.shared.toggle(urls, keyTarget: table)
    }

    fileprivate func moveSelection(_ delta: Int) {
        guard !results.isEmpty else { return }
        let cur = table.selectedRow
        let next = min(max(cur < 0 ? 0 : cur + delta, 0), results.count - 1)
        table.selectRowIndexes([next], byExtendingSelection: false)
        table.scrollRowToVisible(next)
        QuickLookController.shared.update(selectedURLs)
    }

    fileprivate func focusField(appending text: String?) {
        panel.makeFirstResponder(field)
        if let text, let editor = field.currentEditor() {
            editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
            editor.insertText(text)
        }
    }

    fileprivate func deleteBackwardInField() {
        field.currentEditor()?.deleteBackward(nil)
    }

    // MARK: - Field delegate

    func controlTextDidChange(_ obj: Notification) { queryChanged() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        let cmd = NSApp.currentEvent?.modifierFlags.contains(.command) ?? false
        switch sel {
        case #selector(NSResponder.moveDown(_:)):
            guard !results.isEmpty else { return true }
            panel.makeFirstResponder(table)
            moveSelection(table.selectedRow < 0 ? 0 : 1)
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(-1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            openSelected(reveal: cmd)
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        default:
            return false
        }
        return true
    }

    // MARK: - Window

    func windowDidResignKey(_ notification: Notification) {
        // Losing focus closes, except to our own Quick Look panel.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            if self.panel.isKeyWindow || NSApp.keyWindow is QLPreviewPanel { return }
            self.close()
        }
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: SearchResultCell.id, owner: nil) as? SearchResultCell) ?? SearchResultCell()
        cell.configure(results[row], query: field.stringValue.trimmingCharacters(in: .whitespaces))
        return cell
    }

    /// Accent-colored selection even while the caret stays in the search field (like Spotlight).
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let v = (tableView.makeView(withIdentifier: SearchRowView.id, owner: nil) as? SearchRowView) ?? SearchRowView()
        v.panel = panel
        return v
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        QuickLookController.shared.update(selectedURLs)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        row < results.count ? results[row].url as NSURL : nil
    }
}

final class SearchResultsTableView: NSTableView {
    weak var owner: SearchController?

    override func keyDown(with event: NSEvent) {
        guard let owner else { return super.keyDown(with: event) }
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch Int(event.keyCode) {
        case 49: owner.toggleQuickLook()
        case 36, 76: owner.openSelected(reveal: f.contains(.command))
        case 53:
            if QuickLookController.shared.isVisible { QuickLookController.shared.close() } else { owner.close() }
        case 126 where selectedRow <= 0:
            owner.focusField(appending: nil)
        case 125: owner.moveSelection(1)
        case 126: owner.moveSelection(-1)
        default:
            if f.contains(.command), event.charactersIgnoringModifiers == "y" {
                owner.toggleQuickLook()
            } else if f.isDisjoint(with: [.command, .control]), let ch = event.characters, !ch.isEmpty,
                      ch.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
                owner.focusField(appending: ch) // typing goes back to the search field
            } else if Int(event.keyCode) == 51 {
                owner.focusField(appending: nil)
                owner.deleteBackwardInField()
            } else {
                super.keyDown(with: event)
            }
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = QuickLookController.shared
        panel.delegate = QuickLookController.shared
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}
}

final class SearchRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("RihtimSearchRow")
    weak var panel: NSWindow?
    override var isEmphasized: Bool {
        get { panel?.isKeyWindow ?? false }
        set {}
    }
    convenience init() {
        self.init(frame: .zero)
        identifier = Self.id
    }
}

final class SearchResultCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("RihtimSearchCell")
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")
    private var url: URL?

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        icon.imageScaling = .scaleProportionallyUpOrDown
        name.font = .systemFont(ofSize: 14)
        name.lineBreakMode = .byTruncatingMiddle
        path.font = .systemFont(ofSize: 11)
        path.textColor = .secondaryLabelColor
        path.lineBreakMode = .byTruncatingHead
        let texts = NSStackView(views: [name, path])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        [icon, texts].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; addSubview($0) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 32),
            icon.heightAnchor.constraint(equalToConstant: 32),
            texts.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            texts.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.widthAnchor.constraint(lessThanOrEqualToConstant: 600),
            path.widthAnchor.constraint(lessThanOrEqualToConstant: 600),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let emphasized = backgroundStyle == .emphasized
            path.textColor = emphasized ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8) : .secondaryLabelColor
        }
    }

    func configure(_ r: SearchResult, query: String) {
        url = r.url
        let attr = NSMutableAttributedString(string: r.name, attributes: [.font: NSFont.systemFont(ofSize: 14)])
        if let range = r.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: Formatters.locale) {
            attr.addAttribute(.font, value: NSFont.systemFont(ofSize: 14, weight: .semibold), range: NSRange(range, in: r.name))
        }
        name.attributedStringValue = attr
        path.stringValue = Formatters.abbreviatedPath(r.url.deletingLastPathComponent().path)
        let entry = r.entry
        icon.image = IconLoader.shared.cached(entry, points: 32) ?? IconLoader.shared.placeholder(entry)
        IconLoader.shared.load(entry, points: 32) { [weak self] img in
            guard let self, self.url == r.url else { return }
            self.icon.image = img
        }
    }
}

// MARK: - Engine

struct SearchResult {
    let url: URL
    let name: String
    let date: Date?
    let rank: Int

    var entry: FileEntry {
        FileEntry(url: url, values: try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey,
                                                                        .localizedNameKey, .contentModificationDateKey]))
    }
}

final class FolderSearchEngine {
    static let limit = 60
    private let dateKeys = ["kMDItemLastUsedDate", NSMetadataItemFSContentChangeDateKey]
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?
    private var generation = 0
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }()

    func cancel() {
        generation += 1
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        observer = nil
        if let query { queue.addOperation { query.stop() } }
        query = nil
    }

    /// Calls back on the main thread (`finished` = false while the fallback walk is still running).
    func search(_ text: String, scopes: [URL], completion: @escaping ([SearchResult], Bool) -> Void) {
        cancel()
        let gen = generation
        let q = NSMetadataQuery()
        let pattern = "*" + text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "?", with: "\\?") + "*"
        q.predicate = NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, pattern)
        q.searchScopes = scopes
        q.notificationBatchingInterval = 0.05
        q.valueListAttributes = dateKeys   // delivered with the results; asking each item takes seconds
        // Thousands of hits take seconds to read and rank: all of it happens on `queue`.
        q.operationQueue = queue
        let answer: ([SearchResult], Bool) -> Void = { [weak self] results, finished in
            DispatchQueue.main.async { if let self, gen == self.generation { completion(results, finished) } }
        }
        observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: nil) { [weak self, weak q] _ in
            guard let self, let q, !q.isStopped else { return }
            q.disableUpdates()
            let found = self.read(q)
            q.stop()
            let ranked = Self.rank(found, text: text, scopes: scopes)
            answer(ranked, !ranked.isEmpty)
            guard ranked.isEmpty else { return }
            // Spotlight off / folder not indexed → walk the folders ourselves (time-limited).
            DispatchQueue.global(qos: .userInitiated).async {
                answer(Self.rank(Self.walk(scopes, text: text), text: text, scopes: scopes), true)
            }
        }
        query = q
        queue.addOperation {
            if !q.start() { NSLog("Rıhtım: Spotlight query failed to start") }
        }
    }

    private func read(_ q: NSMetadataQuery) -> [(URL, String, Date?)] {
        (0..<min(q.resultCount, 3000)).compactMap { i in
            guard let path = (q.result(at: i) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String else { return nil }
            let date = dateKeys.lazy.compactMap { q.value(ofAttribute: $0, forResultAt: i) as? Date }.first
            return (URL(fileURLWithPath: path), (path as NSString).lastPathComponent, date)
        }
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "tr_TR"))
    }

    /// Exact name < prefix < word prefix < contains; ties → most recently used/changed first.
    static func rank(_ found: [(URL, String, Date?)], text: String, scopes: [URL]) -> [SearchResult] {
        let q = fold(text)
        let scopePaths = scopes.map(\.path)
        var out: [SearchResult] = []
        for (url, name, date) in found {
            let p = url.path
            // Skip hidden files and package contents, and the scope folders themselves.
            if p.contains("/.") || p.contains(".app/") || scopePaths.contains(p) { continue }
            let n = fold(name)
            let base = fold((name as NSString).deletingPathExtension)
            let r: Int
            if base == q || n == q { r = 0 }
            else if n.hasPrefix(q) { r = 1 }
            else if let range = n.range(of: q), range.lowerBound > n.startIndex,
                    " -_.(".contains(n[n.index(before: range.lowerBound)]) { r = 2 }
            else if n.contains(q) { r = 3 }
            else { r = 4 }
            out.append(SearchResult(url: url, name: name, date: date, rank: r))
        }
        out.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            let da = a.date ?? .distantPast, db = b.date ?? .distantPast
            if da != db { return da > db }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        // The Finder name needs a disk look-up: only for the rows that are shown.
        return out.prefix(limit).map {
            SearchResult(url: $0.url, name: FileManager.default.displayName(atPath: $0.url.path), date: $0.date, rank: $0.rank)
        }
    }

    /// Fallback: breadth-limited walk (depth ≤ 8, ≤ 1.5 s, ≤ 40 000 entries).
    static func walk(_ scopes: [URL], text: String) -> [(URL, String, Date?)] {
        let q = fold(text)
        let deadline = Date().addingTimeInterval(1.5)
        var visited = 0
        var out: [(URL, String, Date?)] = []
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        for scope in scopes {
            guard let en = FileManager.default.enumerator(at: scope, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in en {
                visited += 1
                if en.level > 8 { en.skipDescendants() }
                if fold(u.lastPathComponent).contains(q) {
                    out.append((u, u.lastPathComponent, (try? u.resourceValues(forKeys: Set(keys)))?.contentModificationDate))
                }
                if visited > 40_000 || out.count > 2000 || (visited % 256 == 0 && Date() > deadline) { return out }
            }
        }
        return out
    }
}
