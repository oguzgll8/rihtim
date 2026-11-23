import AppKit

/// Test-only widget so the dock's widget hosting can be exercised before the real widgets exist.
/// Used ONLY when `WidgetRegistry.make` returns nil AND the env var RIHTIM_DEBUG_WIDGETS=1.
/// Counts seconds while active, flashes on click, has a peek view for .music / .timer.
final class DockDebugWidget: DockWidget {
    static func make(_ item: DockItem) -> DockWidget? {
        guard ProcessInfo.processInfo.environment["RIHTIM_DEBUG_WIDGETS"] == "1", let spec = item.widget else { return nil }
        return DockDebugWidget(spec: spec)
    }

    static var teardowns = 0

    private(set) var spec: WidgetSpec
    private let tile = NSView()
    private let text = NSTextField(labelWithString: "0")
    private let peek = NSView()
    private let peekText = NSTextField(labelWithString: "0")
    private var timer: Timer?
    private(set) var count = 0
    private(set) var clicks = 0
    private(set) var updates = 0
    private(set) var active = false

    var view: NSView { tile }
    var label: String { "\(spec.type.rawValue) \(count)" }
    var badge: String? { spec.options["badge"] ?? (clicks > 0 ? "\(clicks)" : nil) }
    var onChange: (() -> Void)?
    var peekView: NSView? { [.music, .timer].contains(spec.type) ? peek : nil }

    init(spec: WidgetSpec) {
        self.spec = spec
        for (v, t, size) in [(tile, text, CGFloat(18)), (peek, peekText, CGFloat(12))] {
            v.wantsLayer = true
            v.layer?.cornerRadius = size == 18 ? 12 : 7
            v.layer?.cornerCurve = .continuous
            v.layer?.backgroundColor = color.cgColor
            t.font = .monospacedDigitSystemFont(ofSize: size, weight: .bold)
            t.textColor = .white
            t.alignment = .center
            t.autoresizingMask = [.width, .minYMargin, .maxYMargin]
            t.frame = NSRect(x: 0, y: 0, width: 40, height: size + 6)
            v.frame = NSRect(x: 0, y: 0, width: 40, height: 40)
            t.frame.origin.y = (40 - t.frame.height) / 2
            v.addSubview(t)
        }
    }

    private var color: NSColor {
        switch spec.type {
        case .music: return .systemPink
        case .timer: return .systemOrange
        case .clock: return .systemIndigo
        default: return .systemTeal
        }
    }

    func click(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        clicks += 1
        NSLog("Rıhtım: debug widget \(spec.type.rawValue) click #\(clicks) anchor=\(NSStringFromRect(anchor)) edge=\(edge.rawValue)")
        tile.layer?.backgroundColor = NSColor.white.cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.tile.layer?.backgroundColor = self.color.cgColor
        }
        onChange?()
    }

    func menuItems() -> [NSMenuItem] {
        [DockMenuItem("Debug: reset") { [weak self] in self?.count = 0; self?.clicks = 0; self?.refresh() }]
    }

    func setActive(_ on: Bool) {
        active = on
        timer?.invalidate()
        timer = nil
        guard on else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.count += 1
            self.refresh()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func update(spec new: WidgetSpec) {
        spec = new
        updates += 1
        refresh()
    }

    func teardown() {
        timer?.invalidate()
        timer = nil
        active = false
        DockDebugWidget.teardowns += 1
    }

    private func refresh() {
        text.stringValue = "\(count)"
        peekText.stringValue = "\(count)"
        onChange?()
    }

    var debugInfo: String {
        "debugWidget(\(spec.type.rawValue) active=\(active) count=\(count) clicks=\(clicks) updates=\(updates) options=\(spec.options))"
    }
}
