import AppKit

/// A web address with the site's own icon. The icon is fetched once per host and cached in
/// <config>/favicons; until then (or offline) a colored tile with the domain's first letter.
final class LinkWidget: SystemWidget {
    private let tile = LinkTileCanvas()

    init(item: DockItem) {
        super.init(item: item, canvas: tile)
        load()
    }

    var url: URL? { LinkWidget.normalize(option("url")) }

    static func normalize(_ s: String?) -> URL? {
        guard var s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let u = URL(string: s), let host = u.host, !host.isEmpty else { return nil }
        return u
    }

    static func displayHost(_ u: URL) -> String {
        let h = u.host ?? u.absoluteString
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    private func load() {
        guard let u = url else {
            tile.state = .empty
            setLabel(L("Bağlantı yok", "No link"))
            return
        }
        let host = LinkWidget.displayHost(u)
        setLabel(host)
        tile.state = .letter(host)
        FaviconStore.shared.icon(for: u) { [weak self] icon in
            guard let self, self.url == u, let icon else { return }
            self.tile.state = .icon(icon.image, fullBleed: icon.fullBleed, host: host)
        }
    }

    override func click(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        guard let u = url else { return }
        NSWorkspace.shared.open(u)
    }

    override func menuItems() -> [NSMenuItem] {
        guard let u = url else { return [] }
        return [
            menuItem(L("Bağlantıyı kopyala", "Copy Link"), symbol: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(u.absoluteString, forType: .string)
            },
            menuItem(L("Simgeyi yenile", "Refresh Icon"), symbol: "arrow.clockwise") { [weak self] in
                FaviconStore.shared.forget(u)
                self?.load()
            },
            .separator(),
        ]
    }

    override func specChanged(from old: WidgetSpec) {
        if old.options["url"] != spec.options["url"] { load() }
    }
}

final class LinkTileCanvas: WidgetCanvas {
    enum State { case empty, letter(String), icon(NSImage, fullBleed: Bool, host: String) }

    var state: State = .empty { didSet { needsDisplay = true; crossfade() } }

    private func crossfade() {
        guard window != nil, let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let t = CATransition()
        t.type = .fade
        t.duration = 0.25
        layer.add(t, forKey: "contents")
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = tileRect
        let dark = isDark
        switch state {
        case .empty:
            WidgetDraw.drawNeutralTile(t, dark: dark)
            WidgetDraw.drawSymbol(WidgetDraw.symbol("link", pointSize: 64, weight: .semibold, color: .secondaryLabelColor),
                                  cx: t.midX, cy: t.midY, h: t.height * 0.36)
        case let .letter(host):
            let (a, b) = LinkTileCanvas.colors(for: host)
            WidgetDraw.drawTile(t, top: a, bottom: b, hairline: NSColor(white: 1, alpha: 0.12))
            let letter = String(host.first.map { String($0) } ?? "?").uppercased(with: WidgetFormat.locale)
            let f = WidgetDraw.font(t.height * 0.5, .bold)
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.2)
            sh.shadowOffset = NSSize(width: 0, height: -t.height * 0.015)
            sh.shadowBlurRadius = t.height * 0.03
            sh.set()
            WidgetDraw.text(letter, font: f, color: .white, cx: t.midX, cy: t.midY)
            NSGraphicsContext.restoreGraphicsState()
            WidgetDraw.drawSymbol(WidgetDraw.symbol("globe", pointSize: 32, weight: .bold, color: NSColor(white: 1, alpha: 0.7)),
                                  cx: t.maxX - t.width * 0.2, cy: t.minY + t.height * 0.2, h: t.height * 0.17)
        case let .icon(img, fullBleed, _):
            // Site icons are designed for white; keep the white tile in dark mode too, softened.
            let path = WidgetDraw.drawTile(t, top: dark ? NSColor(white: 0.95, alpha: 1) : .white,
                                           bottom: dark ? NSColor(white: 0.88, alpha: 1) : NSColor(white: 0.95, alpha: 1),
                                           hairline: NSColor(white: 0, alpha: 0.06))
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            NSGraphicsContext.current?.imageInterpolation = .high
            if fullBleed {
                img.draw(in: t, from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                let s = (t.width * 0.58).rounded()
                img.draw(in: NSRect(x: t.midX - s / 2, y: t.midY - s / 2, width: s, height: s), from: .zero, operation: .sourceOver, fraction: 1)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Stable pleasant gradient per host.
    static func colors(for host: String) -> (NSColor, NSColor) {
        var h: UInt64 = 1469598103934665603
        for b in host.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let hue = CGFloat(h % 360) / 360
        let top = NSColor(calibratedHue: hue, saturation: 0.55, brightness: 0.92, alpha: 1)
        let bottom = NSColor(calibratedHue: (hue + 0.04).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.72, alpha: 1)
        return (top, bottom)
    }
}

// MARK: - Favicon fetch + cache

/// Finds a site's best icon: <link rel="apple-touch-icon"/"icon"> from the page head, then
/// /apple-touch-icon.png and /favicon.ico. One fetch per host; results (and misses) cached on disk.
final class FaviconStore {
    static let shared = FaviconStore()

    struct Icon { let image: NSImage; let fullBleed: Bool }
    private struct Meta: Codable { var pixels: Int; var failedAt: Date? }

    private var memory: [String: Icon] = [:]
    private var waiting: [String: [(Icon?) -> Void]] = [:]
    private lazy var dir = WidgetCache.directory("favicons")
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 20
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"]
        return URLSession(configuration: c)
    }()

    private func key(_ u: URL) -> String {
        (u.host ?? "site").lowercased().replacingOccurrences(of: "/", with: "_")
    }

    func forget(_ u: URL) {
        let k = key(u)
        memory[k] = nil
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(k + ".png"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(k + ".json"))
    }

    /// Calls back on the main thread (immediately if cached).
    func icon(for u: URL, _ done: @escaping (Icon?) -> Void) {
        let k = key(u)
        if let i = memory[k] { done(i); return }
        let png = dir.appendingPathComponent(k + ".png"), metaURL = dir.appendingPathComponent(k + ".json")
        let meta = WidgetCache.read(Meta.self, metaURL)
        if let img = NSImage(contentsOf: png) {
            let i = Icon(image: img, fullBleed: (meta?.pixels ?? 0) >= 120)
            memory[k] = i
            done(i)
            return
        }
        // A miss is retried after a week at most.
        if let failed = meta?.failedAt, Date().timeIntervalSince(failed) < 7 * 86400 { done(nil); return }
        if waiting[k] != nil { waiting[k]?.append(done); return }
        waiting[k] = [done]

        fetchBest(for: u) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                var icon: Icon?
                if let (data, rep) = result, let img = NSImage(data: data) {
                    let px = max(rep.pixelsWide, rep.pixelsHigh)
                    let out = FaviconStore.pngData(img, rep: rep)
                    if let out { try? out.write(to: png, options: .atomic) }
                    WidgetCache.write(Meta(pixels: px), metaURL)
                    icon = Icon(image: out.flatMap(NSImage.init(data:)) ?? img, fullBleed: px >= 120)
                    self.memory[k] = icon
                } else {
                    WidgetCache.write(Meta(pixels: 0, failedAt: Date()), metaURL)
                }
                let cbs = self.waiting.removeValue(forKey: k) ?? []
                cbs.forEach { $0(icon) }
            }
        }
    }

    private static func pngData(_ img: NSImage, rep: NSImageRep) -> Data? {
        let px = max(16, min(512, max(rep.pixelsWide, rep.pixelsHigh)))
        guard let bmp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bmp)
        NSGraphicsContext.current?.imageInterpolation = .high
        rep.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        return bmp.representation(using: .png, properties: [:])
    }

    private struct Candidate { let url: URL; let size: Int; let touch: Bool }

    /// Scheme, host and port only.
    private static func root(of u: URL) -> URL? {
        var c = URLComponents()
        c.scheme = u.scheme ?? "https"
        c.host = u.host
        c.port = u.port
        return c.url
    }

    /// Asks for the site's front page, never the full address: that may be a one-time or private link.
    private func fetchBest(for link: URL, _ done: @escaping ((Data, NSImageRep)?) -> Void) {
        guard let page = Self.root(of: link) else { done(nil); return }
        var req = URLRequest(url: page)
        req.setValue("text/html", forHTTPHeaderField: "Accept")
        CappedFetch.start(req, in: session, limit: 600_000) { [weak self] data, resp, _ in
            guard let self else { return }
            let base = resp?.url ?? page
            var cands: [Candidate] = []
            if let data, let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                cands = FaviconStore.parse(html: html, base: base)
            }
            if let r = Self.root(of: base) {
                cands.append(Candidate(url: r.appendingPathComponent("apple-touch-icon.png"), size: 180, touch: true))
                cands.append(Candidate(url: r.appendingPathComponent("favicon.ico"), size: 32, touch: false))
            }
            // Biggest first, touch icons win ties.
            cands.sort { $0.size != $1.size ? $0.size > $1.size : ($0.touch && !$1.touch) }
            var seen = Set<URL>()
            self.tryNext(cands.filter { seen.insert($0.url).inserted }, done)
        }
    }

    private func tryNext(_ list: [Candidate], _ done: @escaping ((Data, NSImageRep)?) -> Void) {
        guard let c = list.first else { done(nil); return }
        CappedFetch.start(URLRequest(url: c.url), in: session, limit: 5_000_000) { [weak self] data, resp, _ in
            let ok = (resp as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            if ok, let data, data.count > 60, let img = NSImage(data: data),
               let rep = img.representations.max(by: { max($0.pixelsWide, $0.pixelsHigh) < max($1.pixelsWide, $1.pixelsHigh) }),
               (16...4096).contains(max(rep.pixelsWide, rep.pixelsHigh)) {
                done((data, rep))
            } else {
                self?.tryNext(Array(list.dropFirst()), done)
            }
        }
    }

    private static func parse(html: String, base: URL) -> [Candidate] {
        let head: Substring = html.range(of: "</head>", options: .caseInsensitive).map { html[..<$0.lowerBound] } ?? Substring(html)
        guard let tagRE = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]),
              let attrRE = try? NSRegularExpression(pattern: "([a-zA-Z-]+)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)") else { return [] }
        let s = String(head)
        let ns = s as NSString
        var out: [Candidate] = []
        for m in tagRE.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range)
            let tns = tag as NSString
            var attrs: [String: String] = [:]
            for a in attrRE.matches(in: tag, range: NSRange(location: 0, length: tns.length)) {
                let k = tns.substring(with: a.range(at: 1)).lowercased()
                var v = tns.substring(with: a.range(at: 2))
                if v.hasPrefix("\"") || v.hasPrefix("'") { v = String(v.dropFirst().dropLast()) }
                attrs[k] = v.replacingOccurrences(of: "&amp;", with: "&")
            }
            guard let rel = attrs["rel"]?.lowercased(), let href = attrs["href"], !href.isEmpty,
                  rel.split(separator: " ").contains(where: { $0 == "icon" || $0.hasPrefix("apple-touch-icon") }),
                  !rel.contains("mask-icon"), let u = URL(string: href, relativeTo: base)?.absoluteURL else { continue }
            if (attrs["type"] ?? "").contains("svg") || u.pathExtension.lowercased() == "svg" { continue }
            let touch = rel.contains("apple-touch-icon")
            var size = touch ? 180 : 32
            if let sz = attrs["sizes"]?.lowercased().split(separator: " ").compactMap({ Int($0.split(separator: "x").first ?? "") }).max() {
                size = sz
            }
            out.append(Candidate(url: u, size: size, touch: touch))
        }
        return out
    }
}
