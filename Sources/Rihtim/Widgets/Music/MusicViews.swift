import AppKit

/// Shared drawing bits for the music cell / player.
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
        // Web pages choose these numbers: keep them in range for Int.
        let t = s.isNaN ? 0 : Int(min(max(s, 0), 359_999))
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
