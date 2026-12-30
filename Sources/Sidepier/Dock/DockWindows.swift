import AppKit

/// Borderless, non-activating panel at Dock level: never takes focus from the frontmost app.
final class DockPanel: NSPanel {
    /// Only while the dock is used with the keyboard. A dock opened by mouse never takes the keys.
    var allowsKey = false
    var onResignKey: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false               // the background carries its own layer shadow (no stale window shadow while sliding)
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        worksWhenModal = true
        animationBehavior = .none
        isMovable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        acceptsMouseMovedEvents = true
        setAccessibilityRole(.toolbar)
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    func setBehavior(hideInFullscreen: Bool) {
        var b: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if !hideInFullscreen { b.insert(.fullScreenAuxiliary) }
        collectionBehavior = b
    }
}

/// 2 pt invisible strip on the screen edge. Mouse rest or a file drag reveals the dock.
final class EdgeTriggerWindow: NSPanel {
    weak var controller: DockController?

    init(edge: DockEdge) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 2, height: 2),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above normal windows, below the menu bar (the top edge uses a pointer watcher instead, so
        // menu-bar clicks are never swallowed).
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        isOpaque = false
        // Not fully transparent: the window server only routes mouse / drag events to painted pixels.
        backgroundColor = NSColor(white: 0.5, alpha: 0.012)
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isMovable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let v = EdgeTriggerView()
        v.owner = self
        contentView = v
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class EdgeTriggerView: NSView {
    weak var owner: EdgeTriggerWindow?
    private var area: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .rihtimDockItem])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { owner?.controller?.edgeEntered() }
    override func mouseExited(with event: NSEvent) { owner?.controller?.edgeExited() }
    /// A click on the strip reveals right away (no need to wait).
    override func mouseDown(with event: NSEvent) { owner?.controller?.reveal() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        owner?.controller?.edgeDragEntered()
        return []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { owner?.controller?.edgeExited() }
}
