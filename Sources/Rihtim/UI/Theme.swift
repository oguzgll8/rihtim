import AppKit

/// OWNER: UI agent (D). Every visual constant lives here so dock, grid and settings match.
///
/// Backgrounds returned by `makeDockBackground()` / `makePanelBackground()` are
/// `ThemeBackgroundView`s: they follow `settings.background` and `settings.appearance`
/// live (they observe `.rihtimSettingsChanged` themselves), so callers only add them as
/// the bottom-most subview filling the content view (autoresizing is already set).
/// The hosting window should be non-opaque, `backgroundColor = .clear`, `hasShadow = true`.
enum Theme {
    /// Background for a dock panel (glass / solid / clear per settings), corner radius applied.
    static func makeDockBackground() -> NSView { ThemeBackgroundView(role: .dock) }
    /// Background for the folder grid / shelf / search panels.
    static func makePanelBackground() -> NSView { ThemeBackgroundView(role: .panel) }

    static var dockCornerRadius: CGFloat { 18 }
    static var panelCornerRadius: CGFloat { 14 }

    static var labelFont: NSFont { .systemFont(ofSize: 11, weight: .medium) }
    /// Dock / grid label colour. On the "clear" background labels sit right on the
    /// wallpaper, so pair it with `labelShadow`.
    static var labelColor: NSColor { .labelColor }
    static var secondaryLabelColor: NSColor { .secondaryLabelColor }
    /// Soft text shadow that keeps labels readable over any wallpaper (nil when not needed).
    static var labelShadow: NSShadow? { labelShadow(for: ConfigStore.shared.settings.background) }

    static func labelShadow(for style: BackgroundStyle) -> NSShadow? { labelShadow(for: DockStyle(background: style)) }

    /// Labels need the shadow when little but wallpaper is behind them.
    static func labelShadow(for style: DockStyle) -> NSShadow? {
        let bg = background(for: style)
        guard bg != .glass, fillOpacity(for: style) < 0.5 else { return nil }
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.55)
        s.shadowOffset = NSSize(width: 0, height: -0.5)
        s.shadowBlurRadius = 2.5
        return s
    }
    /// Rounded highlight behind a hovered icon / grid cell.
    static var hoverColor: NSColor { NSColor.labelColor.withAlphaComponent(0.12) }
    /// Highlight for a pressed / drop-target cell.
    static var activeColor: NSColor { NSColor.controlAccentColor.withAlphaComponent(0.28) }
    static var hoverCornerRadius: CGFloat { 10 }
    /// Thin divider drawn for `.separator` items (like the native Dock's divider).
    static var separatorColor: NSColor { NSColor.labelColor.withAlphaComponent(0.22) }

    /// nil = follow the system. Apply with `window.appearance = Theme.appearance`.
    /// (StatusMenu also sets `NSApp.appearance`, so every Rıhtım window follows it.)
    static var appearance: NSAppearance? {
        switch ConfigStore.shared.settings.appearance {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Per-dock look (nil fields of `DockStyle` = the global setting / theme default)

    static let maxCornerRadius: CGFloat = 40

    static func background(for s: DockStyle) -> BackgroundStyle { s.background ?? ConfigStore.shared.settings.background }

    static func cornerRadius(for s: DockStyle) -> CGFloat {
        s.cornerRadius.map { min(max(CGFloat($0), 0), maxCornerRadius) } ?? dockCornerRadius
    }

    /// "#RRGGBB" → colour. Anything else is ignored (nil).
    static func color(hex: String?) -> NSColor? {
        guard let hex, hex.count == 7, hex.hasPrefix("#"), hex.dropFirst().allSatisfy(\.isHexDigit),
              let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    static func hex(_ c: NSColor) -> String? {
        guard let c = c.usingColorSpace(.sRGB) else { return nil }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    /// Strength of the fill: the dock's own value, else what suits its style.
    static func fillOpacity(for s: DockStyle, dark: Bool = false) -> CGFloat {
        if let o = s.opacity { return min(max(CGFloat(o), 0), 1) }
        let tinted = color(hex: s.tint) != nil
        switch background(for: s) {
        case .glass: return tinted ? 0.35 : (dark ? 0.03 : 0.14)
        case .solid: return 0.98
        case .clear: return tinted ? 0.30 : 0.16
        }
    }

    /// A tinted dock is drawn light or dark by its tint, so labels keep at least 4.5:1 on the tint.
    /// Set it on the dock's window too.
    static func appearance(for s: DockStyle) -> NSAppearance? {
        guard let c = color(hex: s.tint) else { return appearance }
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        return NSAppearance(named: luminance > 0.179 ? .aqua : .darkAqua)
    }

    /// .hudWindow is the closest public material to the native Dock's frosted bar;
    /// .popover matches Finder / Stack popovers for the grid panels.
    static func material(for role: ThemeBackgroundView.Role) -> NSVisualEffectView.Material {
        role == .dock ? .hudWindow : .popover
    }

    /// Stretchable rounded mask for `NSVisualEffectView.maskImage`.
    static func maskImage(cornerRadius r: CGFloat) -> NSImage {
        let edge = 2 * r + 1
        let img = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        return img
    }
}

/// Dock / panel background that follows the theme settings live.
final class ThemeBackgroundView: NSView {
    enum Role { case dock, panel }

    let role: Role
    /// Follows `dockStyle.cornerRadius`; defaults to `Theme.dockCornerRadius` / `Theme.panelCornerRadius`.
    var cornerRadius: CGFloat { didSet { if cornerRadius != oldValue { refresh() } } }
    /// Forces a style (settings previews); nil = `dockStyle.background`, then `settings.background`.
    var styleOverride: Rihtim.BackgroundStyle? { didSet { refresh() } }
    /// Per-dock look (nil fields follow the global settings).
    var dockStyle = DockStyle() {
        didSet {
            guard dockStyle != oldValue else { return }
            cornerRadius = role == .panel && dockStyle.cornerRadius == nil ? Theme.panelCornerRadius : Theme.cornerRadius(for: dockStyle)
            refresh()
        }
    }
    /// Settings previews blend with the window content instead of the desktop.
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow { didSet { refresh() } }

    private let effect = NSVisualEffectView()
    private let tint = NSView()
    private let border = HairlineBorderView()
    private var drawnRadius: CGFloat = -1
    private var observer: NSObjectProtocol?

    init(role: Role, frame: NSRect = .zero) {
        self.role = role
        self.cornerRadius = role == .dock ? Theme.dockCornerRadius : Theme.panelCornerRadius
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        for v in [effect, tint, border] as [NSView] {
            v.frame = bounds
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
        effect.state = .active
        tint.wantsLayer = true
        observer = NotificationCenter.default.addObserver(forName: .rihtimSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    /// Backgrounds never take clicks themselves.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var look: DockStyle {
        var s = dockStyle
        if let styleOverride { s.background = styleOverride }
        return s
    }

    private func refresh() {
        appearance = Theme.appearance(for: dockStyle)
        effect.material = Theme.material(for: role)
        effect.blendingMode = blendingMode
        effect.isHidden = Theme.background(for: look) != .glass
        tint.layer?.cornerCurve = .continuous
        tint.layer?.masksToBounds = true
        updateRadius()
        updateColors()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateRadius()
    }

    /// Never rounder than a half circle on the short side.
    private func updateRadius() {
        let side = min(bounds.width, bounds.height)
        let r = side > 0 ? min(cornerRadius, side / 2) : cornerRadius
        guard r != drawnRadius else { return }
        drawnRadius = r
        effect.maskImage = Theme.maskImage(cornerRadius: r)
        tint.layer?.cornerRadius = r
        border.cornerRadius = r
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let look = look
        let style = Theme.background(for: look)
        let base: NSColor
        if let c = Theme.color(hex: look.tint) {
            base = c
        } else if style == .solid || look.opacity != nil {
            base = NSColor(calibratedWhite: dark ? 0.17 : 0.965, alpha: 1)
        } else {
            // Glass: a whisper of white gives the material the slightly milky look of the native Dock.
            base = style == .clear && dark ? .black : .white
        }
        tint.layer?.backgroundColor = base.withAlphaComponent(Theme.fillOpacity(for: look, dark: dark)).cgColor
        border.isDark = dark
        border.strong = style == .clear
        border.needsDisplay = true
    }
}

/// 0.5 pt hairline like the native Dock: a light inner edge plus a faint dark outer edge.
private final class HairlineBorderView: NSView {
    var cornerRadius: CGFloat = 18 { didSet { needsDisplay = true } }
    var isDark = false
    var strong = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: cornerRadius, yRadius: cornerRadius)
        outer.lineWidth = 0.5
        (isDark ? NSColor.black.withAlphaComponent(0.55) : NSColor.black.withAlphaComponent(strong ? 0.16 : 0.10)).setStroke()
        outer.stroke()

        let r = max(0, cornerRadius - 0.5)
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: r, yRadius: r)
        inner.lineWidth = 0.5
        let a: CGFloat = isDark ? (strong ? 0.30 : 0.20) : (strong ? 0.55 : 0.45)
        NSColor.white.withAlphaComponent(a).setStroke()
        inner.stroke()
    }
}
