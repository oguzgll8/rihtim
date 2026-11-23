import AppKit

/// Neutral tile + ring gauge + centered value. Used by battery, CPU, memory and the timer.
final class GaugeCanvas: WidgetCanvas {
    enum Part {
        case text(String, scale: CGFloat)      // scale relative to the main font size
        case symbol(String, scale: CGFloat, color: NSColor?)
    }

    private let ring = RingLayers()

    /// Center content, drawn on one baseline.
    var parts: [Part] = [] { didSet { needsDisplay = true } }
    /// Shorter content used when the tile is small (e.g. "24 dk" instead of "24:51").
    var compactParts: [Part]? { didSet { needsDisplay = true } }
    /// Small caption under the value (only drawn when there is room).
    var caption: String? { didSet { needsDisplay = true } }
    /// Big symbol instead of a ring + value (e.g. "no battery").
    var placeholderSymbol: String? { didSet { ring.track.isHidden = placeholderSymbol != nil; ring.fill.isHidden = placeholderSymbol != nil; needsDisplay = true } }
    var ringColor: NSColor = .systemGreen { didSet { refreshColors() } }
    var valueColor: NSColor? { didSet { needsDisplay = true } }
    var dimmed = false { didSet { needsDisplay = true; refreshColors() } }
    /// Font weight/size tuning per widget.
    var mainScale: CGFloat = 1

    override init(frame: NSRect) {
        super.init(frame: frame)
        ring.add(to: layer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func set(value: CGFloat, animated: Bool) { ring.set(value, animated: animated && window != nil) }

    private var ringDiameter: CGFloat { tileRect.width * 0.80 }
    private var ringWidth: CGFloat { max(2.5, tileRect.width * 0.085) }

    override func layoutLayers() {
        let t = tileRect
        ring.layout(center: CGPoint(x: t.midX, y: t.midY), diameter: ringDiameter, lineWidth: ringWidth, bounds: bounds)
        ring.track.contentsScale = window?.backingScaleFactor ?? 2
        ring.fill.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func updateLayerColors() {
        let track = isDark ? NSColor(white: 1, alpha: 0.12) : NSColor(white: 0, alpha: 0.08)
        ring.setColors(track: track, fill: dimmed ? ringColor.withAlphaComponent(0.45) : ringColor)
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = tileRect
        let dark = isDark
        WidgetDraw.drawNeutralTile(t, dark: dark)
        let ink = valueColor ?? (dark ? NSColor(white: 0.97, alpha: 1) : NSColor(white: 0.1, alpha: 1))
        let secondary = dark ? NSColor(white: 1, alpha: 0.55) : NSColor(white: 0, alpha: 0.5)

        if let ph = placeholderSymbol {
            let showCaption = caption != nil && t.width >= 40
            let cy = showCaption ? t.midY + t.height * 0.08 : t.midY
            WidgetDraw.drawSymbol(WidgetDraw.symbol(ph, pointSize: 64, weight: .medium, color: secondary),
                                  cx: t.midX, cy: cy, h: t.height * 0.34)
            if showCaption, let caption {
                let f = WidgetDraw.fitting(caption, width: t.width * 0.8, max: t.height * 0.14, weight: .semibold)
                WidgetDraw.text(caption, font: f, color: secondary, cx: t.midX, cy: t.minY + t.height * 0.24)
            }
            return
        }

        let inner = ringDiameter - ringWidth * 2
        let showCaption = caption != nil && t.width >= 40
        let mainSize = inner * (showCaption ? 0.40 : 0.46) * mainScale
        let cy = showCaption ? t.midY + inner * 0.08 : t.midY
        let color = dimmed ? ink.withAlphaComponent(0.55) : ink
        drawParts(maxWidth: inner * 0.9, mainSize: mainSize, cx: t.midX, cy: cy, color: color)

        if showCaption, let caption {
            let f = WidgetDraw.fitting(caption, width: inner * 0.8, max: inner * 0.17, weight: .bold)
            WidgetDraw.text(caption, font: f, color: secondary, cx: t.midX, cy: cy - mainSize * 0.5 - inner * 0.14, kern: 0.3)
        }
    }

    private func drawParts(maxWidth: CGFloat, mainSize: CGFloat, cx: CGFloat, cy: CGFloat, color: NSColor) {
        var size = mainSize
        var pieces: [(NSAttributedString?, NSImage?, NSSize)] = []
        func build() -> CGFloat {
            pieces = []
            var w: CGFloat = 0
            let list = (tileRect.width < 40 ? compactParts : nil) ?? parts
            for p in list {
                switch p {
                case let .text(s, scale):
                    let f = WidgetDraw.font(size * scale, scale < 1 ? .bold : .bold, mono: true)
                    let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color, .kern: -size * 0.02])
                    let sz = a.size()
                    pieces.append((a, nil, sz))
                    w += sz.width
                case let .symbol(name, scale, c):
                    let img = WidgetDraw.symbol(name, pointSize: 64, weight: .bold, color: c ?? color)
                    let h = size * scale
                    let sw = img.map { h * $0.size.width / max(1, $0.size.height) } ?? 0
                    pieces.append((nil, img, NSSize(width: sw, height: h)))
                    w += sw + size * 0.04
                }
            }
            return w
        }
        var total = build()
        while total > maxWidth && size > 5 { size -= 0.5; total = build() }
        let capH = WidgetDraw.font(size, .bold).capHeight
        let baseline = cy - capH / 2
        var x = cx - total / 2
        for (a, img, sz) in pieces {
            if let a {
                let f = a.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                a.draw(at: NSPoint(x: x, y: baseline + (f?.descender ?? 0)))
                x += sz.width
            } else if let img {
                img.draw(in: NSRect(x: x, y: cy - sz.height / 2, width: sz.width, height: sz.height))
                x += sz.width + size * 0.04
            }
        }
    }
}
