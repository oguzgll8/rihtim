import AppKit

/// Shared drawing bits for the music cell / peek / player.
enum MusicArt {
    /// Placeholder tile gradient (indigo → pink), slightly deeper in dark mode.
    static func tileColors(dark: Bool) -> [CGColor] {
        dark ? [NSColor(srgbRed: 0.36, green: 0.30, blue: 0.86, alpha: 1).cgColor,
                NSColor(srgbRed: 0.80, green: 0.25, blue: 0.52, alpha: 1).cgColor]
             : [NSColor(srgbRed: 0.45, green: 0.40, blue: 0.98, alpha: 1).cgColor,
                NSColor(srgbRed: 0.96, green: 0.36, blue: 0.60, alpha: 1).cgColor]
    }

    static func cgImage(_ image: NSImage?, pixels: CGFloat) -> CGImage? {
        guard let image else { return nil }
        var r = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        return image.cgImage(forProposedRect: &r, context: nil, hints: nil)
    }

    private static var iconCache: [String: CGImage] = [:]

    /// App icon of the playing source, 128 px (crisp as a small badge at 2x).
    static func sourceIcon(_ info: NowPlayingInfo?) -> CGImage? {
        guard let id = info?.bundleID else { return nil }
        if let c = iconCache[id] { return c }
        guard let icon = info?.sourceIcon, let cg = cgImage(icon, pixels: 128) else { return nil }
        iconCache[id] = cg
        return cg
    }

    /// Two colours sampled from the artwork (top / bottom halves), for tinting.
    static func palette(_ image: NSImage?) -> (NSColor, NSColor)? {
        guard let cg = cgImage(image, pixels: 64) else { return nil }
        let w = 8, h = 8
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        func avg(_ rows: Range<Int>) -> NSColor {
            var r = 0.0, g = 0.0, b = 0.0, n = 0.0
            for y in rows { for x in 0..<w {
                let i = (y * w + x) * 4
                r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2]); n += 1
            } }
            return NSColor(srgbRed: r / n / 255, green: g / n / 255, blue: b / n / 255, alpha: 1)
        }
        // CGContext rows start at the top in memory.
        return (avg(0..<h / 2), avg(h / 2..<h))
    }

    static func time(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// Three little bars that bounce while music plays. GPU-only animation; started/stopped explicitly.
final class EqualizerLayer: CALayer {
    private let bars = [CALayer(), CALayer(), CALayer()]
    private(set) var animating = false

    override init() {
        super.init()
        for b in bars {
            b.backgroundColor = NSColor.white.cgColor
            b.anchorPoint = CGPoint(x: 0.5, y: 0)
            addSublayer(b)
        }
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    var barColor: CGColor = NSColor.white.cgColor {
        didSet { bars.forEach { $0.backgroundColor = barColor } }
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let b = bounds
        let gap = max(1, (b.width * 0.16).rounded())
        let w = max(1.5, ((b.width - gap * 2) / 3))
        for (i, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: w, height: b.height)
            bar.position = CGPoint(x: CGFloat(i) * (w + gap) + w / 2, y: 0)
            bar.cornerRadius = w / 2
        }
        CATransaction.commit()
        if !animating { setRest() }
    }

    private func setRest() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() { bar.transform = CATransform3DMakeScale(1, [0.45, 0.8, 0.6][i], 1) }
        CATransaction.commit()
    }

    func setAnimating(_ on: Bool) {
        guard on != animating else { return }
        animating = on
        if !on {
            bars.forEach { $0.removeAllAnimations() }
            setRest()
            return
        }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (i, bar) in bars.enumerated() {
            let a = CABasicAnimation(keyPath: "transform.scale.y")
            a.fromValue = [0.25, 0.35, 0.3][i]
            a.toValue = 1.0
            a.duration = reduce ? 1.6 : [0.42, 0.55, 0.36][i]
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.beginTime = CACurrentMediaTime() - Double(i) * 0.13
            bar.add(a, forKey: "eq")
        }
    }
}

/// The square shown in the dock cell: artwork (or placeholder tile), source badge, bars while playing.
final class MusicCellView: NSView {
    private let shadowLayer = CALayer()
    private let artLayer = CALayer()
    private let tileLayer = CAGradientLayer()
    private let noteView = NSImageView()
    private let eqPill = CALayer()
    private let eq = EqualizerLayer()
    private let badgeLayer = CALayer()

    private var info: NowPlayingInfo?
    private var shownArtworkID = -1
    var active = false { didSet { updateAnimation() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        autoresizingMask = [.width, .height]
        guard let root = layer else { return }
        root.masksToBounds = false

        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.28
        shadowLayer.shadowOffset = CGSize(width: 0, height: -1)
        root.addSublayer(shadowLayer)

        tileLayer.startPoint = CGPoint(x: 0, y: 1)
        tileLayer.endPoint = CGPoint(x: 1, y: 0)
        tileLayer.cornerCurve = .continuous
        tileLayer.masksToBounds = true
        root.addSublayer(tileLayer)

        artLayer.contentsGravity = .resizeAspectFill
        artLayer.minificationFilter = .trilinear
        artLayer.cornerCurve = .continuous
        artLayer.masksToBounds = true
        artLayer.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
        root.addSublayer(artLayer)

        noteView.imageScaling = .scaleProportionallyUpOrDown
        noteView.contentTintColor = .white
        addSubview(noteView)

        eqPill.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
        eqPill.cornerCurve = .continuous
        eqPill.addSublayer(eq)
        root.addSublayer(eqPill)

        badgeLayer.contentsGravity = .resizeAspect
        badgeLayer.minificationFilter = .trilinear
        badgeLayer.shadowColor = NSColor.black.cgColor
        badgeLayer.shadowOpacity = 0.3
        badgeLayer.shadowRadius = 1.5
        badgeLayer.shadowOffset = CGSize(width: 0, height: -0.5)
        root.addSublayer(badgeLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The dock handles every click itself.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    func show(_ newInfo: NowPlayingInfo?) {
        info = newInfo
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let hasArt = newInfo?.artwork != nil
        if newInfo?.artworkID != shownArtworkID || !hasArt {
            shownArtworkID = newInfo?.artworkID ?? -1
            artLayer.contents = MusicArt.cgImage(newInfo?.artwork, pixels: 512)
        }
        artLayer.isHidden = !hasArt
        tileLayer.isHidden = hasArt
        noteView.isHidden = hasArt
        badgeLayer.contents = MusicArt.sourceIcon(newInfo)
        badgeLayer.isHidden = badgeLayer.contents == nil
        eqPill.isHidden = !(newInfo?.playing ?? false)
        CATransaction.commit()
        let label = newInfo.map { [$0.title, $0.artist].filter { !$0.isEmpty }.joined(separator: " — ") }
        setAccessibilityLabel(label ?? L("Çalan yok", "Nothing playing"))
        updateColors()
        needsLayout = true
        updateAnimation()
    }

    override func layout() {
        super.layout()
        let s = min(bounds.width, bounds.height)
        let r = NSRect(x: (bounds.width - s) / 2, y: (bounds.height - s) / 2, width: s, height: s)
        let radius = (s * 0.22).rounded()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in [artLayer, tileLayer] as [CALayer] { l.frame = r; l.cornerRadius = radius }
        artLayer.borderWidth = 0.5
        shadowLayer.frame = r
        shadowLayer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: r.size), cornerWidth: radius, cornerHeight: radius, transform: nil)
        shadowLayer.shadowRadius = max(1.5, s * 0.04)

        let ns = (s * 0.5).rounded()
        noteView.frame = NSRect(x: r.midX - ns / 2, y: r.midY - ns / 2, width: ns, height: ns)
        noteView.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: ns * 0.8, weight: .semibold))

        let bs = max(14, (s * 0.38).rounded())
        badgeLayer.frame = CGRect(x: r.maxX - bs + bs * 0.12, y: r.minY - bs * 0.12, width: bs, height: bs)

        let ph = max(10, (s * 0.26).rounded()), pw = (ph * 1.25).rounded()
        let inset = max(3, (s * 0.08).rounded())
        eqPill.frame = CGRect(x: r.minX + inset, y: r.minY + inset, width: pw, height: ph)
        eqPill.cornerRadius = ph * 0.32
        let ew = (pw * 0.56).rounded(), eh = (ph * 0.58).rounded()
        eq.frame = CGRect(x: ((pw - ew) / 2).rounded(), y: ((ph - eh) / 2).rounded(), width: ew, height: eh)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tileLayer.colors = MusicArt.tileColors(dark: dark)
        shadowLayer.shadowOpacity = dark ? 0.4 : 0.22
        artLayer.borderColor = (dark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.10)).cgColor
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimation()
    }

    private func updateAnimation() {
        eq.setAnimating(active && window != nil && (info?.playing ?? false))
    }
}

/// Shown at the screen edge while the dock is hidden: mini cover + bars. Lays itself out for the
/// shape the dock gives it: square → bars over the cover; tall → bars under; wide → bars beside.
final class MusicPeekView: NSView {
    private let artLayer = CALayer()
    private let tileLayer = CAGradientLayer()
    private let note = NSImageView()
    private let pill = CALayer()
    private let eq = EqualizerLayer()
    private var info: NowPlayingInfo?
    private var shownArtworkID = -1
    private var occlusionObserver: NSObjectProtocol?
    /// Called when the view enters / leaves a window (the widget keeps the service alive meanwhile).
    var onWindowChange: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        autoresizingMask = [.width, .height]
        guard let root = layer else { return }
        tileLayer.startPoint = CGPoint(x: 0, y: 1)
        tileLayer.endPoint = CGPoint(x: 1, y: 0)
        for l in [tileLayer, artLayer] as [CALayer] {
            l.cornerCurve = .continuous
            l.masksToBounds = true
            root.addSublayer(l)
        }
        artLayer.contentsGravity = .resizeAspectFill
        artLayer.minificationFilter = .trilinear
        note.contentTintColor = .white
        addSubview(note)
        pill.cornerCurve = .continuous
        pill.addSublayer(eq)
        root.addSublayer(pill)
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    func show(_ newInfo: NowPlayingInfo?) {
        info = newInfo
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let hasArt = newInfo?.artwork != nil
        if newInfo?.artworkID != shownArtworkID || !hasArt {
            shownArtworkID = newInfo?.artworkID ?? -1
            artLayer.contents = MusicArt.cgImage(newInfo?.artwork, pixels: 160)
        }
        artLayer.isHidden = !hasArt
        tileLayer.isHidden = hasArt
        note.isHidden = hasArt
        CATransaction.commit()
        updateColors()
        needsLayout = true
        updateAnimation()
    }

    private enum Shape { case square, tall, wide }
    private var shape: Shape {
        let w = bounds.width, h = bounds.height
        if h > w * 1.4 { return .tall }
        if w > h * 1.4 { return .wide }
        return .square
    }

    override func layout() {
        super.layout()
        let b = bounds
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let cover: CGRect, bars: CGRect
        switch shape {
        case .square where artLayer.isHidden:
            // No cover: the bars replace the note in the middle of the tile.
            let s = min(b.width, b.height)
            cover = CGRect(x: (b.width - s) / 2, y: (b.height - s) / 2, width: s, height: s)
            let eh = (s * 0.42).rounded(), ew = (eh * 0.95).rounded()
            pill.frame = CGRect(x: (cover.midX - ew / 2).rounded(), y: (cover.midY - eh / 2).rounded(), width: ew, height: eh)
            pill.backgroundColor = nil
            bars = CGRect(origin: .zero, size: pill.frame.size)
        case .square:
            let s = min(b.width, b.height)
            cover = CGRect(x: (b.width - s) / 2, y: (b.height - s) / 2, width: s, height: s)
            let ph = (s * 0.42).rounded(), pw = (ph * 1.3).rounded()
            pill.frame = CGRect(x: cover.midX - pw / 2, y: cover.minY + (s * 0.1).rounded(), width: pw, height: ph)
            pill.cornerRadius = ph * 0.32
            pill.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
            bars = CGRect(x: (pw * 0.22).rounded(), y: (ph * 0.2).rounded(), width: (pw * 0.56).rounded(), height: (ph * 0.6).rounded())
        case .tall:
            let s = b.width
            cover = CGRect(x: 0, y: b.height - s, width: s, height: s)
            let free = b.height - s
            let eh = min(free - 6, s * 0.5).rounded(), ew = (eh * 0.95).rounded()
            pill.frame = CGRect(x: (s - ew) / 2, y: ((free - eh) / 2).rounded(), width: ew, height: eh)
            pill.backgroundColor = nil
            bars = CGRect(origin: .zero, size: pill.frame.size)
        case .wide:
            let s = b.height
            cover = CGRect(x: 0, y: 0, width: s, height: s)
            let free = b.width - s
            let eh = (s * 0.5).rounded(), ew = min(free - 6, eh * 0.95).rounded()
            pill.frame = CGRect(x: s + ((free - ew) / 2).rounded(), y: ((s - eh) / 2).rounded(), width: ew, height: eh)
            pill.backgroundColor = nil
            bars = CGRect(origin: .zero, size: pill.frame.size)
        }
        let radius = (min(cover.width, cover.height) * 0.24).rounded()
        for l in [tileLayer, artLayer] as [CALayer] { l.frame = cover; l.cornerRadius = radius }
        eq.frame = bars
        let ns = (cover.width * 0.55).rounded()
        note.frame = NSRect(x: cover.midX - ns / 2, y: cover.midY - ns / 2, width: ns, height: ns)
        note.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: ns * 0.8, weight: .semibold))
        note.isHidden = !artLayer.isHidden || shape == .square
        CATransaction.commit()
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tileLayer.colors = MusicArt.tileColors(dark: dark)
        // Beside / under the cover the bars sit on the dock edge background: follow the label colour.
        if shape == .square { eq.barColor = NSColor.white.cgColor } else {
            var c = NSColor.labelColor.cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance { c = NSColor.labelColor.withAlphaComponent(0.85).cgColor }
            eq.barColor = c
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        if let w = window {
            occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                self?.updateAnimation()
            }
        }
        onWindowChange?(window != nil)
        updateAnimation()
    }

    private func updateAnimation() {
        let visible = window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
        eq.setAnimating(visible && (info?.playing ?? false))
    }
}
