import AppKit

/// OWNER: UI agent (D). 1024×1024 app icon drawn in code (build.sh calls --render-icon).
///
/// Motif: a calm blue-teal harbour at dusk with a frosted glass dock bar standing at the
/// left edge like a quay ("rıhtım"), holding three macOS-style blue folders.
/// Geometry follows the Big Sur+ grid: 824 pt body on a 1024 canvas (100 pt margin),
/// continuous-corner squircle, soft drop shadow.
enum AppIcon {
    static func renderPNG(to url: URL) -> Bool {
        let px = 1024
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let gc = NSGraphicsContext(bitmapImageRep: rep) else { return false }
        rep.size = NSSize(width: px, height: px)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        gc.cgContext.clear(CGRect(x: 0, y: 0, width: px, height: px))
        draw(in: gc.cgContext, side: CGFloat(px))
        gc.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            return true
        } catch {
            return false
        }
    }

    /// The icon at any size (onboarding, about tab, alerts). Uses the bundled icon when present.
    static func image(size: CGFloat) -> NSImage {
        if Bundle.main.url(forResource: "AppIcon", withExtension: "icns") != nil,
           let icon = NSImage(named: "AppIcon") ?? Bundle.main.image(forResource: "AppIcon") {
            let copy = icon.copy() as! NSImage
            copy.size = NSSize(width: size, height: size)
            return copy
        }
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: ctx, side: rect.width)
            return true
        }
    }

    // MARK: drawing (design space 1024 × 1024, y up)

    private static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: a)
    }

    private static func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                   colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    }

    /// Rounded square with continuous (curvature-matched) corners like Apple's icon tiles:
    /// straight edges joined by superellipse quadrants (n = 4) spanning `c` points.
    private static func squircle(_ r: CGRect, corner c: CGFloat = 300, n: CGFloat = 4) -> CGPath {
        let p = CGMutablePath()
        let centers = [CGPoint(x: r.maxX - c, y: r.maxY - c), CGPoint(x: r.minX + c, y: r.maxY - c),
                       CGPoint(x: r.minX + c, y: r.minY + c), CGPoint(x: r.maxX - c, y: r.minY + c)]
        let steps = 90
        for (q, center) in centers.enumerated() {
            for i in 0...steps {
                let t = (CGFloat(q) + CGFloat(i) / CGFloat(steps)) * .pi / 2
                let cs = cos(t), sn = sin(t)
                let x = center.x + c * (cs < 0 ? -1 : 1) * pow(abs(cs), 2 / n)
                let y = center.y + c * (sn < 0 ? -1 : 1) * pow(abs(sn), 2 / n)
                if q == 0 && i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
        }
        p.closeSubpath()
        return p
    }

    /// CG shadows ignore the CTM, so scale them with the drawing size.
    private static func setShadow(_ ctx: CGContext, _ dx: CGFloat, _ dy: CGFloat, _ blur: CGFloat, _ color: CGColor) {
        let k = abs(ctx.ctm.a)
        ctx.setShadow(offset: CGSize(width: dx * k, height: dy * k), blur: blur * k, color: color)
    }

    private static func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    static func draw(in ctx: CGContext, side: CGFloat) {
        ctx.saveGState()
        ctx.scaleBy(x: side / 1024, y: side / 1024)
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)

        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = squircle(body)

        // Drop shadow under the whole tile.
        ctx.saveGState()
        setShadow(ctx, 0, -12, 28, rgb(0x000000, 0.32))
        ctx.addPath(shape)
        ctx.setFillColor(rgb(0x0B4F7A))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()

        let horizon: CGFloat = 440
        // Sky: deep blue at the top, pale near the horizon.
        ctx.drawLinearGradient(gradient([(0, rgb(0x1F5FC4)), (0.55, rgb(0x3E95E0)), (1, rgb(0xA6E2F6))]),
                               start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: horizon), options: [])
        // Sea: teal at the horizon, deep blue at the bottom.
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: 1024, height: horizon))
        ctx.drawLinearGradient(gradient([(0, rgb(0x1FB0C2)), (0.45, rgb(0x0F7FA6)), (1, rgb(0x08406E))]),
                               start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: 100), options: [])
        ctx.restoreGState()

        // Low sun glow on the right horizon + its reflection.
        ctx.drawRadialGradient(gradient([(0, rgb(0xFFFFFF, 0.70)), (0.25, rgb(0xE9FBFF, 0.35)), (1, rgb(0xFFFFFF, 0))]),
                               startCenter: CGPoint(x: 712, y: horizon + 8), startRadius: 0,
                               endCenter: CGPoint(x: 712, y: horizon + 8), endRadius: 330, options: [])
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: 1024, height: horizon))
        ctx.translateBy(x: 712, y: horizon)
        ctx.scaleBy(x: 0.45, y: 1.0)
        ctx.drawRadialGradient(gradient([(0, rgb(0xFFFFFF, 0.42)), (1, rgb(0xFFFFFF, 0))]),
                               startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 300, options: [])
        ctx.restoreGState()

        // Horizon line + calm wave strokes.
        ctx.setFillColor(rgb(0xFFFFFF, 0.35))
        ctx.fill(CGRect(x: 100, y: horizon - 1.5, width: 824, height: 3))
        ctx.setLineCap(.round)
        let waves: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (520, 860, 392, 0.30), (600, 800, 350, 0.22), (470, 700, 300, 0.20),
            (640, 900, 262, 0.16), (520, 760, 212, 0.13),
        ]
        for (x0, x1, y, a) in waves {
            ctx.setStrokeColor(rgb(0xFFFFFF, a))
            ctx.setLineWidth(7)
            ctx.move(to: CGPoint(x: x0, y: y))
            ctx.addLine(to: CGPoint(x: x1, y: y))
            ctx.strokePath()
        }

        drawDockBar(ctx)

        // Glossy top light + fine inner edge, like Apple's tiles.
        ctx.drawLinearGradient(gradient([(0, rgb(0xFFFFFF, 0.20)), (1, rgb(0xFFFFFF, 0))]),
                               start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 600), options: [])
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        ctx.addPath(shape)
        ctx.setStrokeColor(rgb(0xFFFFFF, 0.28))
        ctx.setLineWidth(4)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.restoreGState()
    }

    private static func drawDockBar(_ ctx: CGContext) {
        let bar = CGRect(x: 168, y: 206, width: 236, height: 612)
        let barPath = rounded(bar, 74)

        // Shadow + its soft reflection on the water.
        ctx.saveGState()
        setShadow(ctx, 10, -16, 44, rgb(0x00264A, 0.45))
        ctx.addPath(barPath)
        ctx.setFillColor(rgb(0x0D5B8F, 0.35))
        ctx.fillPath()
        ctx.restoreGState()

        // Frosted glass: brighter, desaturated scene + vertical sheen.
        ctx.saveGState()
        ctx.addPath(barPath)
        ctx.clip()
        ctx.drawLinearGradient(gradient([(0, rgb(0xEEF9FF, 0.70)), (0.5, rgb(0xD6EFFB, 0.58)), (1, rgb(0xC2E4F5, 0.60))]),
                               start: CGPoint(x: 0, y: bar.maxY), end: CGPoint(x: 0, y: bar.minY), options: [])
        ctx.drawLinearGradient(gradient([(0, rgb(0xFFFFFF, 0.38)), (0.35, rgb(0xFFFFFF, 0.0))]),
                               start: CGPoint(x: bar.minX, y: 0), end: CGPoint(x: bar.maxX, y: 0), options: [])
        ctx.restoreGState()

        // Hairlines: bright inner edge, faint dark outer edge (like the macOS Dock).
        ctx.addPath(barPath)
        ctx.setStrokeColor(rgb(0x0A3E66, 0.22))
        ctx.setLineWidth(3)
        ctx.strokePath()
        ctx.addPath(rounded(bar.insetBy(dx: 4, dy: 4), 70))
        ctx.setStrokeColor(rgb(0xFFFFFF, 0.85))
        ctx.setLineWidth(4)
        ctx.strokePath()

        // Three folders; the middle one is "hovered".
        let cx = bar.midX
        let ys: [CGFloat] = [670, 512, 354]
        let hover = CGRect(x: cx - 92, y: ys[1] - 74, width: 184, height: 148)
        ctx.addPath(rounded(hover, 34))
        ctx.setFillColor(rgb(0xFFFFFF, 0.45))
        ctx.fillPath()
        for y in ys { drawFolder(ctx, center: CGPoint(x: cx, y: y), width: 146) }
    }

    /// macOS Big Sur-style folder: darker back with tab, lighter front panel, crisp top highlight.
    private static func drawFolder(_ ctx: CGContext, center c: CGPoint, width w: CGFloat) {
        let h = w * 0.78
        let r = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
        let corner = w * 0.075

        ctx.saveGState()
        setShadow(ctx, 0, -4, 10, rgb(0x003A66, 0.35))
        // Back panel with tab.
        let back = CGMutablePath()
        let tabW = w * 0.42, tabH = h * 0.12
        back.move(to: CGPoint(x: r.minX, y: r.minY + corner))
        back.addLine(to: CGPoint(x: r.minX, y: r.maxY - corner))
        back.addQuadCurve(to: CGPoint(x: r.minX + corner, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        back.addLine(to: CGPoint(x: r.minX + tabW - corner, y: r.maxY))
        back.addQuadCurve(to: CGPoint(x: r.minX + tabW + corner * 0.6, y: r.maxY - tabH),
                          control: CGPoint(x: r.minX + tabW + corner * 0.1, y: r.maxY))
        back.addLine(to: CGPoint(x: r.maxX - corner, y: r.maxY - tabH))
        back.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - tabH - corner), control: CGPoint(x: r.maxX, y: r.maxY - tabH))
        back.addLine(to: CGPoint(x: r.maxX, y: r.minY + corner))
        back.addQuadCurve(to: CGPoint(x: r.maxX - corner, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        back.addLine(to: CGPoint(x: r.minX + corner, y: r.minY))
        back.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + corner), control: CGPoint(x: r.minX, y: r.minY))
        back.closeSubpath()
        ctx.addPath(back)
        ctx.setFillColor(rgb(0x2E8FDB))
        ctx.fillPath()
        ctx.restoreGState()

        // Front panel.
        let front = CGRect(x: r.minX, y: r.minY, width: w, height: h * 0.76)
        let frontPath = rounded(front, corner)
        ctx.saveGState()
        ctx.addPath(frontPath)
        ctx.clip()
        ctx.drawLinearGradient(gradient([(0, rgb(0x86D3FB)), (1, rgb(0x4FB0F0))]),
                               start: CGPoint(x: 0, y: front.maxY), end: CGPoint(x: 0, y: front.minY), options: [])
        ctx.setFillColor(rgb(0xFFFFFF, 0.65))
        ctx.fill(CGRect(x: front.minX, y: front.maxY - 4, width: w, height: 4))
        ctx.restoreGState()
    }
}
