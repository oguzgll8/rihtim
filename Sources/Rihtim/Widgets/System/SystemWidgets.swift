import AppKit
import SwiftUI

/// OWNER: System-widgets agent. clock, date, battery, cpu, memory, timer, link, weather, calendar.
enum SystemWidgets {
    static func make(_ item: DockItem) -> DockWidget? {
        guard let spec = item.widget else { return nil }
        switch spec.type {
        case .clock: return ClockWidget(item: item)
        case .date: return DateWidget(item: item)
        case .battery: return BatteryWidget(item: item)
        case .cpu: return CPUWidget(item: item)
        case .memory: return MemoryWidget(item: item)
        case .timer: return TimerWidget(item: item)
        case .link: return LinkWidget(item: item)
        case .weather: return WeatherWidget(item: item)
        case .calendar: return CalendarWidget(item: item)
        case .music: return nil
        }
    }
}

/// Widgets that can show a detail panel; the gallery renders it without opening a panel.
protocol WidgetDetailProviding: AnyObject {
    func makeDetailView() -> NSView?
}

// MARK: - Base class

/// Shared plumbing. Implements every protocol requirement so subclass overrides are always used
/// (protocol-extension defaults would otherwise shadow them).
class SystemWidget: DockWidget, WidgetDetailProviding {
    let itemID: UUID
    private(set) var spec: WidgetSpec
    let canvas: WidgetCanvas
    private(set) var isActive = false
    var onChange: (() -> Void)?

    var view: NSView { canvas }
    var label: String { _label }
    var badge: String? { nil }
    var peekView: NSView? { nil }

    private var _label = ""

    init(item: DockItem, canvas: WidgetCanvas) {
        itemID = item.id
        spec = item.widget ?? WidgetSpec(type: .clock)
        self.canvas = canvas
    }

    func option(_ key: String) -> String? {
        let v = spec.options[key]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (v?.isEmpty ?? true) ? nil : v
    }

    /// Sets the label and tells the cell only when it actually changed.
    func setLabel(_ s: String) {
        guard s != _label else { return }
        _label = s
        onChange?()
    }

    func click(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        guard let v = makeDetailView() else { return }
        WidgetPopover.shared.toggle(owner: self, content: v, anchor: anchor, edge: edge, screen: screen)
    }

    func menuItems() -> [NSMenuItem] { [] }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        activeChanged(active)
    }

    /// Override: start/stop timers. Called only on real changes.
    func activeChanged(_ active: Bool) {}

    func update(spec newSpec: WidgetSpec) {
        let old = spec
        spec = newSpec
        if old != newSpec { specChanged(from: old) }
    }

    /// Override: re-read options.
    func specChanged(from old: WidgetSpec) {}

    func makeDetailView() -> NSView? { nil }

    func teardown() {
        if isActive { isActive = false; activeChanged(false) }
        WidgetPopover.shared.close(owner: self)
        onChange = nil
    }

    /// Menu item with a closure action.
    func menuItem(_ title: String, symbol: String? = nil, checked: Bool = false, _ action: @escaping () -> Void) -> NSMenuItem {
        let mi = ClosureMenuItem(title, symbol: symbol, handler: action)
        mi.state = checked ? .on : .off
        return mi
    }
}

// MARK: - Canvas

/// The widget's square view. Vector-drawn in `draw(_:)` at whatever size the cell gives it;
/// animated parts are sublayers laid out in `layoutLayers()`.
class WidgetCanvas: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        autoresizingMask = [.width, .height]
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// The icon body (like app icons: ~9% margin for the shadow and the dock's spacing).
    var tileRect: NSRect { WidgetDraw.tileRect(bounds) }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed {
            needsDisplay = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layoutLayers()
            CATransaction.commit()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        refreshColors()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        layer?.sublayers?.forEach { setScale($0, scale) }
        needsDisplay = true
    }

    private func setScale(_ l: CALayer, _ s: CGFloat) {
        l.contentsScale = s
        l.sublayers?.forEach { setScale($0, s) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        refreshColors()
        layoutLayers()
        CATransaction.commit()
    }

    /// Override: position sublayers for `bounds`.
    func layoutLayers() {}
    /// Override: set CGColors (runs with the view's appearance current).
    func updateLayerColors() {}

    func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance { self.updateLayerColors() }
    }

    /// A short ripple from the tile (timer finished etc.).
    func pulse(color: NSColor, times: Int = 3) {
        guard let root = layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let ring = CAShapeLayer()
        let r = tileRect
        ring.frame = bounds
        ring.path = WidgetDraw.squirclePath(r).cgPath
        ring.fillColor = nil
        ring.strokeColor = color.cgColor
        ring.lineWidth = max(2, r.width * 0.06)
        ring.opacity = 0
        ring.contentsScale = window?.backingScaleFactor ?? 2
        root.addSublayer(ring)

        let scale = CABasicAnimation(keyPath: "transform")
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        var t = CATransform3DMakeTranslation(c.x, c.y, 0)
        t = CATransform3DScale(t, 1.16, 1.16, 1)
        t = CATransform3DTranslate(t, -c.x, -c.y, 0)
        scale.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        scale.toValue = NSValue(caTransform3D: t)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0.9, 0]
        fade.keyTimes = [0, 0.25, 1]
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.9
        group.repeatCount = Float(times)
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "pulse")
        CATransaction.commit()
    }
}

// MARK: - Drawing helpers

enum WidgetDraw {
    static func tileRect(_ b: NSRect) -> NSRect {
        let inset = (b.width * 0.09 * 2).rounded() / 2
        return b.insetBy(dx: inset, dy: inset)
    }

    /// Apple-style squircle (superellipse, n = 5).
    static func squirclePath(_ r: NSRect) -> NSBezierPath {
        let p = NSBezierPath()
        let a = r.width / 2, b = r.height / 2
        let cx = r.midX, cy = r.midY
        let n: CGFloat = 5
        let steps = 240
        for i in 0..<steps {
            let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
            let ct = cos(t), st = sin(t)
            let x = cx + a * (ct < 0 ? -1 : 1) * pow(abs(ct), 2 / n)
            let y = cy + b * (st < 0 ? -1 : 1) * pow(abs(st), 2 / n)
            if i == 0 { p.move(to: NSPoint(x: x, y: y)) } else { p.line(to: NSPoint(x: x, y: y)) }
        }
        p.close()
        return p
    }

    /// Draws the icon body with a soft drop shadow and a vertical gradient. Returns its path.
    @discardableResult
    static func drawTile(_ r: NSRect, top: NSColor, bottom: NSColor, hairline: NSColor? = nil) -> NSBezierPath {
        let path = squirclePath(r)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowOffset = NSSize(width: 0, height: -max(0.5, r.width * 0.02))
        sh.shadowBlurRadius = max(1, r.width * 0.05)
        sh.shadowColor = NSColor.black.withAlphaComponent(0.28)
        sh.set()
        bottom.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -90)
        if let hairline {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            hairline.setStroke()
            path.lineWidth = max(1, r.width * 0.024)
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
        return path
    }

    /// The neutral tile used by the gauge widgets (follows light/dark).
    @discardableResult
    static func drawNeutralTile(_ r: NSRect, dark: Bool) -> NSBezierPath {
        if dark {
            return drawTile(r, top: NSColor(white: 0.25, alpha: 1), bottom: NSColor(white: 0.15, alpha: 1),
                            hairline: NSColor(white: 1, alpha: 0.10))
        }
        return drawTile(r, top: NSColor(white: 1, alpha: 1), bottom: NSColor(white: 0.92, alpha: 1),
                        hairline: NSColor(white: 0, alpha: 0.05))
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight, rounded: Bool = true, mono: Bool = false) -> NSFont {
        var f = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        if rounded, let d = f.fontDescriptor.withDesign(.rounded), let rf = NSFont(descriptor: d, size: size) { f = rf }
        if mono {
            let d = f.fontDescriptor.addingAttributes([.featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
            ]]])
            f = NSFont(descriptor: d, size: size) ?? f
        }
        return f
    }

    static func size(_ s: String, _ font: NSFont) -> NSSize {
        (s as NSString).size(withAttributes: [.font: font])
    }

    /// Draws `s` centered horizontally on `cx`, with its cap height centered on `cy`.
    static func text(_ s: String, font: NSFont, color: NSColor, cx: CGFloat, cy: CGFloat, kern: CGFloat = 0) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: kern]
        let sz = (s as NSString).size(withAttributes: attrs)
        let baselineY = cy - font.capHeight / 2
        let origin = NSPoint(x: cx - (sz.width - kern) / 2, y: baselineY + font.descender)
        (s as NSString).draw(at: origin, withAttributes: attrs)
    }

    /// Largest font size (≤ max) for which `s` fits `width`.
    static func fitting(_ s: String, width: CGFloat, max: CGFloat, weight: NSFont.Weight, mono: Bool = false) -> NSFont {
        var size = max
        while size > 5 {
            let f = font(size, weight, mono: mono)
            if self.size(s, f).width <= width { return f }
            size -= 0.25
        }
        return font(5, weight, mono: mono)
    }

    static func symbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight = .semibold, multicolor: Bool = false,
                       color: NSColor? = nil) -> NSImage? {
        var cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        if multicolor { cfg = cfg.applying(.preferringMulticolor()) }
        if let color { cfg = cfg.applying(NSImage.SymbolConfiguration(paletteColors: [color])) }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    }

    /// Draws a symbol fitted (aspect) into a box centered at (cx, cy) with height `h`.
    static func drawSymbol(_ img: NSImage?, cx: CGFloat, cy: CGFloat, h: CGFloat) {
        guard let img, img.size.height > 0 else { return }
        let w = h * img.size.width / img.size.height
        img.draw(in: NSRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h))
    }

    /// green → yellow → orange → red as `v` (0…1) crosses `warn` and `high`.
    static func loadColor(_ v: Double, warn: Double = 0.6, high: Double = 0.85) -> NSColor {
        let green = NSColor.systemGreen, yellow = NSColor.systemYellow, orange = NSColor.systemOrange, red = NSColor.systemRed
        let calm = warn * 0.75
        if v <= calm { return green }
        if v <= warn { return green.blended(withFraction: CGFloat((v - calm) / (warn - calm)), of: yellow) ?? yellow }
        if v <= high { return yellow.blended(withFraction: CGFloat((v - warn) / (high - warn)), of: orange) ?? orange }
        return orange.blended(withFraction: CGFloat(min(1, (v - high) / max(0.01, (1 - high) * 0.6))), of: red) ?? red
    }
}

// MARK: - Ring gauge layers

/// Track + progress arc, animated with a spring when the value changes.
final class RingLayers {
    let track = CAShapeLayer()
    let fill = CAShapeLayer()
    private(set) var value: CGFloat = 0

    init() {
        for l in [track, fill] {
            l.fillColor = nil
            l.lineCap = .round
            l.actions = ["strokeColor": NSNull(), "path": NSNull(), "lineWidth": NSNull(), "bounds": NSNull(), "position": NSNull()]
        }
        fill.strokeEnd = 0
    }

    func add(to root: CALayer?) {
        root?.addSublayer(track)
        root?.addSublayer(fill)
    }

    /// Circle centered at `center`; the stroke sits fully inside `diameter`.
    func layout(center: CGPoint, diameter: CGFloat, lineWidth: CGFloat, bounds: CGRect) {
        let r = (diameter - lineWidth) / 2
        let path = CGMutablePath()
        // Start at 12 o'clock, go clockwise.
        path.addArc(center: center, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for l in [track, fill] {
            l.frame = bounds
            l.path = path
            l.lineWidth = lineWidth
        }
    }

    func setColors(track t: NSColor, fill f: NSColor) {
        track.strokeColor = t.cgColor
        fill.strokeColor = f.cgColor
    }

    func set(_ v: CGFloat, animated: Bool) {
        let v = min(1, max(0, v))
        let old = fill.presentation()?.strokeEnd ?? fill.strokeEnd
        value = v
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.strokeEnd = v
        CATransaction.commit()
        guard animated, abs(old - v) > 0.001, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CASpringAnimation(keyPath: "strokeEnd")
        a.fromValue = old
        a.toValue = v
        a.damping = 18
        a.stiffness = 140
        a.mass = 1
        a.duration = a.settlingDuration
        fill.add(a, forKey: "value")
    }
}

// MARK: - Timers

/// Repeating timer aligned to wall-clock boundaries (every `interval` seconds), with tolerance.
final class AlignedTicker {
    private var timer: Timer?
    private let interval: TimeInterval
    private let tick: () -> Void

    init(interval: TimeInterval, tick: @escaping () -> Void) {
        self.interval = interval
        self.tick = tick
    }

    var isRunning: Bool { timer != nil }

    func start() {
        stop()
        let now = Date().timeIntervalSince1970
        // A few ms after the boundary so the displayed second/minute has really changed.
        let next = (floor(now / interval) + 1) * interval + 0.02
        let t = Timer(fire: Date(timeIntervalSince1970: next), interval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        t.tolerance = min(0.5, interval * 0.04)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    deinit { timer?.invalidate() }
}

// MARK: - Locale / formatting

enum WidgetFormat {
    static var locale: Locale { Locale(identifier: Lang.isTurkish ? "tr_TR" : "en_US") }

    static func percent(_ v: Int) -> String { L("%\(v)", "\(v)%") }

    static func time(_ d: Date, twentyFour: Bool = true) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.dateFormat = twentyFour ? "HH:mm" : "h:mm a"
        return f.string(from: d)
    }

    static func string(_ d: Date, template: String) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }

    static func bytes(_ b: UInt64) -> String {
        let gb = Double(b) / 1_073_741_824
        let s: String
        if gb >= 1 { s = String(format: gb >= 10 ? "%.0f GB" : "%.1f GB", gb) } else { s = String(format: "%.0f MB", Double(b) / 1_048_576) }
        return Lang.isTurkish ? s.replacingOccurrences(of: ".", with: ",") : s
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func hoursMinutes(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return L("\(m) dk", "\(m) min") }
        return m == 0 ? L("\(h) sa", "\(h) h") : L("\(h) sa \(m) dk", "\(h) h \(m) min")
    }
}

/// Small files the widgets own (they can't write the config): favicons, weather, timer state.
enum WidgetCache {
    static func directory(_ name: String) -> URL {
        let d = ConfigStore.shared.directory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(T.self, from: data)
    }

    static func write<T: Encodable>(_ value: T, _ url: URL) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        if let data = try? enc.encode(value) { try? data.write(to: url, options: .atomic) }
    }
}

// MARK: - Popover panel

/// One widget detail panel at a time, next to the dock cell, closed by an outside click.
final class WidgetPopover {
    static let shared = WidgetPopover()

    private var panel: RihtimPanel?
    private weak var owner: AnyObject?
    private let monitor = OutsideClickMonitor()

    func isShowing(owner o: AnyObject) -> Bool { owner === o && panel?.isVisible == true }

    func toggle(owner o: AnyObject, content: NSView, anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        if isShowing(owner: o) { close(); return }
        show(owner: o, content: content, anchor: anchor, edge: edge, screen: screen)
    }

    func show(owner o: AnyObject, content: NSView, anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        close(animated: false)
        let size = content.fittingSize
        let p = RihtimPanel(size: size)
        let container = p.installThemedBackground()
        content.frame = container.bounds
        content.autoresizingMask = [.width, .height]
        container.addSubview(content)
        p.setFrame(PanelPlacement.frame(size: size, anchor: anchor, edge: edge, screen: screen), display: false)
        p.onCancel = { [weak self] in self?.close() }
        panel = p
        owner = o
        p.animateIn(from: edge)
        monitor.start(owns: { [weak p] w in w === p }, onOutside: { [weak self] in self?.close() })
    }

    func close(owner o: AnyObject) {
        if owner === o { close() }
    }

    func close(animated: Bool = true) {
        monitor.stop()
        guard let p = panel else { return }
        panel = nil
        owner = nil
        if animated { p.animateOut { p.orderOut(nil) } } else { p.orderOut(nil) }
    }
}

/// Hosting view whose buttons work on the first click in the non-activating panel.
final class WidgetHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Wraps SwiftUI detail content in a hosting view sized to fit.
func widgetDetail<V: View>(_ v: V) -> NSView {
    let h = WidgetHostingView(rootView: v)
    h.sizingOptions = [.intrinsicContentSize]
    h.frame.size = h.fittingSize
    return h
}

// MARK: - Shared SwiftUI pieces

struct DetailHeader: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let subtitle { Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
    }
}

struct StatRow: View {
    let title: String
    let value: String
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let tint { Circle().fill(tint).frame(width: 7, height: 7) }
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().fontWeight(.medium)
        }
        .font(.system(size: 12))
    }
}

/// Colored button that keeps its color in the non-key panel (system prominent buttons turn gray).
struct FilledButtonStyle: ButtonStyle {
    let tint: Color
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 13 : 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, large ? 14 : 9)
            .padding(.vertical, large ? 7 : 4)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// Thin capsule bar used in detail panels.
struct MeterBar: View {
    let value: Double
    let tint: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(tint.gradient).frame(width: max(4, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 6)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: value)
    }
}
