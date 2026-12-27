import AppKit
import Quartz

/// OWNER: Folder agent (C). The icon grid / list used by the folder preview and the shelf.
/// Lazy (NSCollectionView reuses cells), icons load async, multi-select, drag out, drop in, Quick Look.
protocol FileGridViewDelegate: AnyObject {
    /// Plain click / Enter. `alternate` = ⌥ held.
    func grid(_ grid: FileGridView, activate entries: [FileEntry], alternate: Bool)
    func grid(_ grid: FileGridView, menuFor entries: [FileEntry]) -> NSMenu?
    /// Drop target: `onto` = folder cell under the cursor, nil = the panel itself.
    func grid(_ grid: FileGridView, operationFor urls: [URL], onto: FileEntry?, copy: Bool) -> NSDragOperation
    func grid(_ grid: FileGridView, acceptDrop urls: [URL], onto: FileEntry?, copy: Bool) -> Bool
    /// ⌘⌫ (and ⌫ on the shelf).
    func grid(_ grid: FileGridView, delete entries: [FileEntry])
    func gridCancel(_ grid: FileGridView)
    /// A drag out of the grid finished.
    func grid(_ grid: FileGridView, dragEnded entries: [FileEntry], operation: NSDragOperation)
}

enum GridMode: String { case grid, list }

final class FileGridView: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    weak var delegate: FileGridViewDelegate?

    static let gridItemSize = NSSize(width: 96, height: 102)
    static let listRowHeight: CGFloat = 24
    static let inset: CGFloat = 10

    let scrollView = NSScrollView()
    let collectionView = FileCollectionView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let emptyIcon = NSImageView()
    private let flowLayout = FileFlowLayout()

    var emptyText = L("Bu klasör boş", "This folder is empty") { didSet { updateEmpty() } }
    var emptySymbol = "folder" { didSet { updateEmpty() } }
    /// Delete key without ⌘ also deletes (shelf: removes references).
    var plainDeleteKey = false

    private(set) var entries: [FileEntry] = []
    private(set) var mode: GridMode = .grid
    private var draggedEntries: [FileEntry] = []
    fileprivate var dropTarget: IndexPath? {
        didSet {
            guard oldValue != dropTarget else { return }
            for ip in [oldValue, dropTarget].compactMap({ $0 }) {
                (collectionView.item(at: ip) as? FileCellItem)?.isDropTarget = (ip == dropTarget)
            }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        flowLayout.sectionInset = NSEdgeInsets(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
        flowLayout.minimumInteritemSpacing = 0
        flowLayout.minimumLineSpacing = 2

        collectionView.grid = self
        collectionView.collectionViewLayout = flowLayout
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.allowsEmptySelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.register(GridCellItem.self, forItemWithIdentifier: GridCellItem.id)
        collectionView.register(ListCellItem.self, forItemWithIdentifier: ListCellItem.id)
        collectionView.registerForDraggedTypes([.fileURL])
        collectionView.setDraggingSourceOperationMask([.copy, .move, .link, .generic, .delete], forLocal: false)
        collectionView.setDraggingSourceOperationMask([.move, .copy, .generic], forLocal: true)

        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: 13, weight: .medium)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyIcon.symbolConfiguration = .init(pointSize: 30, weight: .light)
        emptyIcon.contentTintColor = .tertiaryLabelColor
        let emptyStack = NSStackView(views: [emptyIcon, emptyLabel])
        emptyStack.orientation = .vertical
        emptyStack.spacing = 8
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyStack)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            emptyStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyStack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
        ])
        updateEmpty()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Data

    /// Replaces the contents, keeping the selection (by URL) when `keepSelection`.
    func set(entries new: [FileEntry], keepSelection: Bool = true) {
        let keep = keepSelection ? Set(selectedEntries.map(\.url)) : []
        entries = new
        collectionView.reloadData()
        if !keep.isEmpty {
            let ips = Set(new.indices.filter { keep.contains(new[$0].url) }.map { IndexPath(item: $0, section: 0) })
            collectionView.selectionIndexPaths = ips
        }
        updateEmpty()
        QuickLookController.shared.update(selectedEntries.map(\.url))
    }

    func setMode(_ m: GridMode) {
        guard m != mode else { return }
        mode = m
        flowLayout.minimumLineSpacing = m == .grid ? 2 : 0
        flowLayout.sectionInset = m == .grid
            ? NSEdgeInsets(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
            : NSEdgeInsets(top: 4, left: 6, bottom: 6, right: 6)
        flowLayout.mode = m
        collectionView.reloadData()
        flowLayout.invalidateLayout()
    }

    var selectedEntries: [FileEntry] {
        collectionView.selectionIndexPaths.sorted().compactMap { $0.item < entries.count ? entries[$0.item] : nil }
    }

    func select(indices: [Int]) {
        let ips = Set(indices.filter { $0 >= 0 && $0 < entries.count }.map { IndexPath(item: $0, section: 0) })
        collectionView.selectionIndexPaths = ips
        if let first = ips.min() { collectionView.scrollToItems(at: [first], scrollPosition: .nearestHorizontalEdge) }
        QuickLookController.shared.update(selectedEntries.map(\.url))
    }

    /// Moves the selection by one step (used by the search field's arrow keys).
    func moveSelection(by delta: Int) {
        guard !entries.isEmpty else { return }
        let cur = collectionView.selectionIndexPaths.map(\.item).max() ?? -1
        let next = cur < 0 ? 0 : min(max(cur + delta, 0), entries.count - 1)
        select(indices: [next])
    }

    /// Re-tints selection when the panel becomes/resigns key (accent vs. gray like Finder).
    func refreshLook() {
        collectionView.visibleItems().forEach { ($0 as? FileCellItem)?.updateLook() }
    }

    var columnsInGrid: Int {
        let w = scrollView.contentSize.width - Self.inset * 2
        return max(1, Int(w / Self.gridItemSize.width))
    }

    private func updateEmpty() {
        let empty = entries.isEmpty
        emptyLabel.stringValue = emptyText
        emptyIcon.image = NSImage(systemSymbolName: emptySymbol, accessibilityDescription: nil)
        emptyLabel.superview?.isHidden = !empty
    }

    override func layout() {
        super.layout()
        let w = scrollView.contentView.bounds.width
        if w != laidOutWidth {
            laidOutWidth = w
            if mode == .list { flowLayout.invalidateLayout() }
        }
    }
    private var laidOutWidth: CGFloat = 0

    // MARK: Actions

    func activate(_ es: [FileEntry], alternate: Bool) {
        guard !es.isEmpty else { return }
        delegate?.grid(self, activate: es, alternate: alternate)
    }

    func toggleQuickLook() {
        let urls = selectedEntries.filter { !$0.missing }.map(\.url)
        guard !urls.isEmpty else { NSSound.beep(); return }
        QuickLookController.shared.toggle(urls, keyTarget: collectionView)
    }

    // MARK: NSCollectionViewDataSource

    func collectionView(_ cv: NSCollectionView, numberOfItemsInSection section: Int) -> Int { entries.count }

    func collectionView(_ cv: NSCollectionView, itemForRepresentedObjectAt ip: IndexPath) -> NSCollectionViewItem {
        let id = mode == .grid ? GridCellItem.id : ListCellItem.id
        let item = cv.makeItem(withIdentifier: id, for: ip)
        if let cell = item as? FileCellItem {
            cell.configure(entries[ip.item])
            cell.isDropTarget = ip == dropTarget
        }
        return item
    }

    // MARK: Selection → Quick Look sync

    func collectionView(_ cv: NSCollectionView, didSelectItemsAt ips: Set<IndexPath>) {
        QuickLookController.shared.update(selectedEntries.map(\.url))
    }

    // MARK: Drag out

    func collectionView(_ cv: NSCollectionView, canDragItemsAt ips: Set<IndexPath>, with event: NSEvent) -> Bool {
        ips.allSatisfy { $0.item < entries.count && !entries[$0.item].missing }
    }

    func collectionView(_ cv: NSCollectionView, pasteboardWriterForItemAt ip: IndexPath) -> NSPasteboardWriting? {
        guard ip.item < entries.count, !entries[ip.item].missing else { return nil }
        return entries[ip.item].url as NSURL
    }

    func collectionView(_ cv: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint,
                        forItemsAt ips: Set<IndexPath>) {
        collectionView.dragStarted = true
        draggedEntries = ips.sorted().compactMap { $0.item < entries.count ? entries[$0.item] : nil }
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func collectionView(_ cv: NSCollectionView, draggingSession session: NSDraggingSession, endedAt point: NSPoint,
                        dragOperation op: NSDragOperation) {
        let dragged = draggedEntries
        draggedEntries = []
        delegate?.grid(self, dragEnded: dragged, operation: op)
    }

    // MARK: Drop in

    /// What the current drag carries and what dropping it would do. Asked on every pointer move, so only
    /// worked out once per target (hundreds of files take tens of milliseconds).
    private var drag: (session: Int, urls: [URL], target: URL?, copy: Bool, operation: NSDragOperation)?

    private func droppedURLs(_ info: NSDraggingInfo) -> [URL] {
        if let drag, drag.session == info.draggingSequenceNumber { return drag.urls }
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    private func wantsCopy(_ info: NSDraggingInfo) -> Bool {
        info.draggingSourceOperationMask == .copy || NSEvent.modifierFlags.contains(.option)
    }

    private func folderTarget(_ ip: IndexPath?, _ op: NSCollectionView.DropOperation, urls: [URL]) -> FileEntry? {
        guard op == .on, let ip, ip.item < entries.count else { return nil }
        let e = entries[ip.item]
        guard e.isFolder, !e.missing, !urls.contains(e.url) else { return nil }
        return e
    }

    func collectionView(_ cv: NSCollectionView, validateDrop info: NSDraggingInfo,
                        proposedIndexPath ipPtr: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation opPtr: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let urls = droppedURLs(info)
        guard !urls.isEmpty, let delegate else { dropTarget = nil; return [] }
        let ip = ipPtr.pointee as IndexPath
        let target = folderTarget(ip, opPtr.pointee, urls: urls)
        let copy = wantsCopy(info), session = info.draggingSequenceNumber
        let op: NSDragOperation
        if let drag, drag.session == session, drag.target == target?.url, drag.copy == copy {
            op = drag.operation
        } else {
            op = delegate.grid(self, operationFor: urls, onto: target, copy: copy)
            drag = (session, urls, target?.url, copy, op)
        }
        dropTarget = (target != nil && !op.isEmpty) ? ip : nil
        if target == nil {
            // Drop into the folder itself: show the insertion point at the end.
            opPtr.pointee = .before
            ipPtr.pointee = IndexPath(item: entries.count, section: 0) as NSIndexPath
        }
        return op
    }

    func collectionView(_ cv: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath: IndexPath,
                        dropOperation: NSCollectionView.DropOperation) -> Bool {
        let urls = droppedURLs(info)
        let target = dropTarget.flatMap { $0.item < entries.count ? entries[$0.item] : nil }
        clearDropTarget()
        guard !urls.isEmpty else { return false }
        return delegate?.grid(self, acceptDrop: urls, onto: target, copy: wantsCopy(info)) ?? false
    }

    fileprivate func clearDropTarget() { dropTarget = nil; drag = nil }
}

/// One size for all cells, taken from the present width: asking a delegate means thousands of calls.
private final class FileFlowLayout: NSCollectionViewFlowLayout {
    var mode = GridMode.grid

    override func prepare() {
        let width = collectionView?.enclosingScrollView?.contentView.bounds.width ?? 0
        let size = mode == .grid ? FileGridView.gridItemSize : NSSize(width: max(100, width - 12), height: FileGridView.listRowHeight)
        if itemSize != size { itemSize = size }
        super.prepare()
    }
}

/// Keyboard, click-to-open, context menu and Quick Look hosting.
final class FileCollectionView: NSCollectionView {
    weak var grid: FileGridView?
    var dragStarted = false
    private var pendingClick: (ip: IndexPath?, flags: NSEvent.ModifierFlags)?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Clicking an icon lets the (non-activating) panel take keys so Space/arrows work afterwards.
    override var needsPanelToBecomeKey: Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let ip = indexPathForItem(at: p)
        dragStarted = false
        pendingClick = event.clickCount == 1 ? (ip, event.modifierFlags) : nil
        super.mouseDown(with: event)
        // NSCollectionView tracks the mouse until mouseUp internally; if it did, finish here.
        if NSApp.currentEvent?.type == .leftMouseUp { finishClick() }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        finishClick()
    }

    private func finishClick() {
        guard let click = pendingClick else { return }
        pendingClick = nil
        guard !dragStarted, let ip = click.ip, let grid, ip.item < grid.entries.count else { return }
        let f = click.flags
        if f.contains(.command) || f.contains(.shift) { return } // multi-select
        grid.activate([grid.entries[ip.item]], alternate: f.contains(.option))
    }

    override func keyDown(with event: NSEvent) {
        guard let grid else { return super.keyDown(with: event) }
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch Int(event.keyCode) {
        case 49: // space
            grid.toggleQuickLook()
        case 36, 76: // return / enter
            grid.activate(grid.selectedEntries, alternate: f.contains(.option))
        case 51, 117: // delete / forward delete
            if f.contains(.command) || grid.plainDeleteKey {
                let sel = grid.selectedEntries
                if !sel.isEmpty { grid.delegate?.grid(grid, delete: sel) }
            } else {
                NSSound.beep()
            }
        case 53: // esc
            if QuickLookController.shared.isVisible { QuickLookController.shared.close() } else { grid.delegate?.gridCancel(grid) }
        case 125, 126, 123, 124:
            super.keyDown(with: event)
            QuickLookController.shared.update(grid.selectedEntries.map(\.url))
        default:
            if f.contains(.command), event.charactersIgnoringModifiers == "a" {
                selectAll(nil)
            } else if f.contains(.command), event.charactersIgnoringModifiers == "c" {
                FileOps.copyToPasteboard(grid.selectedEntries.map(\.url))
            } else if f.contains(.command), event.charactersIgnoringModifiers == "y" {
                grid.toggleQuickLook()
            } else if f.contains(.command), event.charactersIgnoringModifiers == "o" {
                grid.activate(grid.selectedEntries, alternate: false)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let grid else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        if let ip = indexPathForItem(at: p) {
            if !selectionIndexPaths.contains(ip) { selectionIndexPaths = [ip] }
        } else {
            selectionIndexPaths = []
        }
        return grid.delegate?.grid(grid, menuFor: grid.selectedEntries)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        grid?.clearDropTarget()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        super.draggingEnded(sender)
        grid?.clearDropTarget()
    }

    // Quick Look via the responder chain too (e.g. when QL panel asks who controls it).
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = QuickLookController.shared
        panel.delegate = QuickLookController.shared
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}
}

// MARK: - Cells

class FileCellItem: NSCollectionViewItem {
    var entry: FileEntry?
    var isDropTarget = false { didSet { updateLook() } }
    var hovering = false { didSet { if hovering != oldValue { updateLook() } } }
    let icon = NSImageView()
    var iconPoints: CGFloat { 64 }

    override var isSelected: Bool { didSet { updateLook() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { updateLook() } }

    func configure(_ e: FileEntry) {
        entry = e
        let loader = IconLoader.shared
        icon.image = loader.cached(e, points: iconPoints) ?? loader.placeholder(e)
        if loader.cached(e, points: iconPoints) == nil {
            let url = e.url
            loader.load(e, points: iconPoints) { [weak self] img in
                guard let self, self.entry?.url == url else { return }
                self.icon.image = img
            }
        }
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(e.name)
        view.alphaValue = e.missing ? 0.4 : 1
        view.toolTip = e.missing ? L("Bulunamadı: ", "Missing: ") + e.url.path : nil
        updateLook()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
        isDropTarget = false
    }

    var windowIsKey: Bool { view.window?.isKeyWindow ?? false }
    func updateLook() {}
}

/// Hover tracking that works while Rıhtım is not the active app.
final class HoverView: NSView {
    var onHover: ((Bool) -> Void)?
    var drawBackground: ((NSRect) -> Void)?
    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func draw(_ dirtyRect: NSRect) { drawBackground?(bounds) }
}

/// Finder icon-view look: 64 pt icon, gray rounded box behind a selected icon, accent pill behind its name.
final class GridCellItem: FileCellItem {
    static let id = NSUserInterfaceItemIdentifier("RihtimGridCell")
    /// Finder wraps the name onto two lines; the second line is truncated in the middle
    /// ("Ekran Resmi" / "2025-03…17.05.39.png"). Each line gets its own selection pill.
    private let line1 = NSTextField(labelWithString: "")
    private let line2 = NSTextField(labelWithString: "")
    private static let maxTextWidth: CGFloat = 86
    private static let splitCache = NSCache<NSString, NSArray>()

    override func loadView() {
        let v = HoverView(frame: NSRect(origin: .zero, size: FileGridView.gridItemSize))
        v.onHover = { [weak self] in self?.hovering = $0 }
        v.drawBackground = { [weak self] b in self?.drawBackground(b) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.frame = NSRect(x: (v.bounds.width - 64) / 2, y: 6, width: 64, height: 64)
        icon.unregisterDraggedTypes()
        v.addSubview(icon)
        for l in [line1, line2] {
            l.font = Theme.labelFont
            l.alignment = .center
            l.wantsLayer = true
            l.layer?.cornerRadius = 4
            l.layer?.cornerCurve = .continuous
            l.isSelectable = false
            v.addSubview(l)
        }
        line1.lineBreakMode = .byClipping
        line2.lineBreakMode = .byTruncatingMiddle
        view = v
    }

    override func configure(_ e: FileEntry) {
        let shadow = Theme.labelShadow
        line1.shadow = shadow
        line2.shadow = shadow
        let (a, b) = Self.split(e.name, font: Theme.labelFont, width: Self.maxTextWidth)
        line1.stringValue = a
        line2.stringValue = b ?? ""
        line2.isHidden = b == nil
        super.configure(e)
        layoutLabels()
    }

    /// First line as wide as word-wrapping allows, the rest as line two.
    static func split(_ text: String, font: NSFont, width: CGFloat) -> (String, String?) {
        let key = "\(font.pointSize)|\(width)|\(text)" as NSString
        if let c = splitCache.object(forKey: key) as? [String] { return (c[0], c.count > 1 ? c[1] : nil) }
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        lm.ensureLayout(for: tc)
        var result: (String, String?) = (text, nil)
        if lm.numberOfGlyphs > 0 {
            var glyphs = NSRange()
            lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: &glyphs)
            let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            if NSMaxRange(chars) < storage.length {
                let ns = text as NSString
                result = (ns.substring(with: chars).trimmingCharacters(in: .whitespaces),
                          ns.substring(from: NSMaxRange(chars)).trimmingCharacters(in: .whitespaces))
            }
        }
        splitCache.setObject((result.1.map { [result.0, $0] } ?? [result.0]) as NSArray, forKey: key)
        return result
    }

    private func layoutLabels() {
        let w = view.bounds.width
        var y: CGFloat = 74
        for l in [line1, line2] where !l.isHidden {
            var s = l.intrinsicContentSize
            s.width = min(ceil(s.width), Self.maxTextWidth) + 8
            s.height = ceil(s.height)
            l.frame = NSRect(x: (w - s.width) / 2, y: y, width: s.width, height: s.height)
            y += s.height
        }
    }

    private func drawBackground(_ b: NSRect) {
        if isSelected || highlightState == .forSelection || isDropTarget {
            let r = NSRect(x: (b.width - 74) / 2, y: 1, width: 74, height: 74)
            let c: NSColor = isDropTarget ? NSColor.controlAccentColor.withAlphaComponent(0.25)
                                          : NSColor.labelColor.withAlphaComponent(0.12)
            c.setFill()
            NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill()
        } else if hovering {
            Theme.hoverColor.withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: b.insetBy(dx: 3, dy: 1), xRadius: 8, yRadius: 8).fill()
        }
    }

    override func updateLook() {
        let selected = isSelected || highlightState == .forSelection
        let key = windowIsKey
        for l in [line1, line2] {
            if selected {
                var bg = (key ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor)
                view.effectiveAppearance.performAsCurrentDrawingAppearance { bg = NSColor(cgColor: bg.cgColor) ?? bg }
                l.layer?.backgroundColor = bg.cgColor
                l.textColor = key ? .alternateSelectedControlTextColor : Theme.labelColor
            } else {
                l.layer?.backgroundColor = nil
                l.textColor = Theme.labelColor
            }
        }
        view.needsDisplay = true
    }
}

/// Finder list-view look: 18 pt icon, name, date modified, size; full-row selection.
final class ListCellItem: FileCellItem {
    static let id = NSUserInterfaceItemIdentifier("RihtimListCell")
    private let name = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")
    private let size = NSTextField(labelWithString: "")
    override var iconPoints: CGFloat { 18 }

    static let dateWidth: CGFloat = 150
    static let sizeWidth: CGFloat = 70

    override func loadView() {
        let v = HoverView(frame: NSRect(x: 0, y: 0, width: 400, height: FileGridView.listRowHeight))
        v.onHover = { [weak self] in self?.hovering = $0 }
        v.drawBackground = { [weak self] b in self?.drawBackground(b) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.unregisterDraggedTypes()
        for (f, font) in [(name, NSFont.systemFont(ofSize: 13)), (date, NSFont.systemFont(ofSize: 12)), (size, NSFont.systemFont(ofSize: 12))] {
            f.font = font
            f.lineBreakMode = .byTruncatingMiddle
            f.cell?.truncatesLastVisibleLine = true
            v.addSubview(f)
        }
        size.alignment = .right
        v.addSubview(icon)
        view = v
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let b = view.bounds
        let h = b.height
        icon.frame = NSRect(x: 8, y: (h - 18) / 2, width: 18, height: 18)
        let textH: CGFloat = 17
        let y = (h - textH) / 2
        size.frame = NSRect(x: b.width - 8 - Self.sizeWidth, y: y, width: Self.sizeWidth, height: textH)
        date.frame = NSRect(x: size.frame.minX - 12 - Self.dateWidth, y: y, width: Self.dateWidth, height: textH)
        name.frame = NSRect(x: 32, y: y, width: max(40, date.frame.minX - 12 - 32), height: textH)
    }

    override func configure(_ e: FileEntry) {
        name.stringValue = e.name
        date.stringValue = Formatters.date(e.modified)
        size.stringValue = e.isFolder ? "--" : Formatters.size(e.size)
        super.configure(e)
        view.needsLayout = true
    }

    private func drawBackground(_ b: NSRect) {
        let selected = isSelected || highlightState == .forSelection
        let r = b.insetBy(dx: 0, dy: 1)
        if isDropTarget {
            NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
        } else if selected {
            (windowIsKey ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        } else if hovering {
            Theme.hoverColor.withAlphaComponent(0.06).setFill()
        } else {
            return
        }
        NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
    }

    override func updateLook() {
        let selected = (isSelected || highlightState == .forSelection) && !isDropTarget
        let onAccent = selected && windowIsKey
        name.textColor = onAccent ? .alternateSelectedControlTextColor : Theme.labelColor
        let secondary: NSColor = onAccent ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.85) : .secondaryLabelColor
        date.textColor = secondary
        size.textColor = secondary
        view.needsDisplay = true
    }
}
