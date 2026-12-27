#if DEV
import AppKit

/// OWNER: System-widgets agent (music agent may add its widget). `--widget-gallery` (isolated runs):
/// a window showing every widget type at several sizes, light and dark, for screenshots, plus two
/// windows with each widget's detail panel (light / dark). Never requests any permission.
/// Prints `GALLERY_WINDOW <name> <windowNumber>` lines so scripts can `screencapture -l` them.
enum WidgetGallery {
    private struct Entry {
        let title: String
        let spec: WidgetSpec
    }

    private static var widgets: [DockWidget] = []
    private static var windows: [NSWindow] = []

    private static var entries: [Entry] {
        var out: [Entry] = []
        for t in WidgetRegistry.catalog {
            switch t {
            case .clock:
                out.append(Entry(title: "clock", spec: WidgetSpec(type: t, options: ["seconds": "1", "24h": "1"])))
            case .calendar:
                out.append(Entry(title: "calendar", spec: WidgetSpec(type: t, options: ["preview": "denied"])))
                out.append(Entry(title: "calendar·örnek", spec: WidgetSpec(type: t, options: ["preview": "sample"])))
            case .weather:
                out.append(Entry(title: "weather", spec: WidgetSpec(type: t, options: ["city": "İstanbul"])))
                out.append(Entry(title: "weather·boş", spec: WidgetSpec(type: t)))
            case .battery:
                out.append(Entry(title: "battery", spec: WidgetSpec(type: t)))
                out.append(Entry(title: "battery·yok", spec: WidgetSpec(type: t, options: ["preview": "nobattery"])))
            case .timer:
                out.append(Entry(title: "timer", spec: WidgetSpec(type: t, options: ["minutes": "25", "break": "5"])))
                out.append(Entry(title: "timer·bekle", spec: WidgetSpec(type: t, options: ["minutes": "25"])))
            case .link:
                out.append(Entry(title: "link", spec: WidgetSpec(type: t, options: ["url": "https://www.apple.com"])))
                out.append(Entry(title: "link·harf", spec: WidgetSpec(type: t, options: ["url": "rihtim.invalid"])))
            default:
                out.append(Entry(title: t.rawValue, spec: WidgetSpec(type: t)))
            }
        }
        return out
    }

    private static func make(_ e: Entry) -> DockWidget? {
        let w = WidgetRegistry.make(DockItem(widget: e.spec))
        if let t = w as? TimerWidget, e.title == "timer" {
            t.start()
        }
        if let c = w as? CPUWidget { c.primeDetail() }
        w?.setActive(true)
        if let wx = w as? WeatherWidget { wx.primeForGallery() }
        if let w { widgets.append(w) }
        return w
    }

    static func show() {
        let light = NSAppearance(named: .aqua)!, dark = NSAppearance(named: .darkAqua)!
        let cells = cellsWindow(light: light, dark: dark)
        let dl = detailWindow(appearance: light, name: "details-light")
        let dd = detailWindow(appearance: dark, name: "details-dark")
        NSApp.activate(ignoringOtherApps: false)
        for (i, (w, name)) in [(cells, "cells"), (dl, "details-light"), (dd, "details-dark")].enumerated() {
            w.orderFrontRegardless()
            windows.append(w)
            print("GALLERY_WINDOW \(name) \(w.windowNumber) index=\(i)")
        }
        fflush(stdout)
    }

    // MARK: Cells

    private static let sizes: [CGFloat] = [40, 52, 72]
    private static let colW: CGFloat = 86

    private static func cellsWindow(light: NSAppearance, dark: NSAppearance) -> NSWindow {
        let list = entries
        let rowH = sizes.map { $0 + 30 }
        let halfH = rowH.reduce(0, +) + 30
        let width = 70 + CGFloat(list.count) * colW + 10
        let height = halfH * 2
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        for (h, appearance) in [(0, dark), (1, light)] {
            let half = NSView(frame: NSRect(x: 0, y: CGFloat(h) * halfH, width: width, height: halfH))
            half.appearance = appearance
            half.wantsLayer = true
            let bg = Theme.makeDockBackground()
            bg.frame = half.bounds
            bg.autoresizingMask = [.width, .height]
            half.addSubview(bg)
            let title = label(h == 1 ? "Açık / Light" : "Koyu / Dark", size: 12, weight: .bold)
            title.frame = NSRect(x: 10, y: halfH - 24, width: 200, height: 18)
            half.addSubview(title)
            var y = halfH - 30
            for (si, s) in sizes.enumerated() {
                y -= rowH[si]
                let sl = label("\(Int(s)) pt", size: 10, weight: .medium)
                sl.textColor = .secondaryLabelColor
                sl.frame = NSRect(x: 8, y: y + 18 + s / 2 - 7, width: 56, height: 14)
                half.addSubview(sl)
                for (ci, e) in list.enumerated() {
                    let x = 70 + CGFloat(ci) * colW
                    if si == 0 {
                        let head = label(e.title, size: 9, weight: .semibold)
                        head.textColor = .tertiaryLabelColor
                        head.alignment = .center
                        head.frame = NSRect(x: x, y: halfH - 24, width: colW, height: 14)
                        half.addSubview(head)
                    }
                    let iconFrame = NSRect(x: x + (colW - s) / 2, y: y + 18, width: s, height: s)
                    let name = label("", size: 11, weight: .medium)
                    name.alignment = .center
                    name.lineBreakMode = .byTruncatingTail
                    name.frame = NSRect(x: x + 2, y: y + 2, width: colW - 4, height: 15)
                    half.addSubview(name)
                    if let w = make(e) {
                        let v = w.view
                        v.frame = iconFrame
                        half.addSubview(v)
                        name.stringValue = w.label
                        w.onChange = { [weak w, weak name] in name?.stringValue = w?.label ?? "" }
                    } else {
                        let dash = label("—", size: s * 0.4, weight: .light)
                        dash.alignment = .center
                        dash.textColor = .tertiaryLabelColor
                        dash.frame = iconFrame.insetBy(dx: 0, dy: s * 0.2)
                        half.addSubview(dash)
                        name.stringValue = e.spec.type.title
                    }
                }
            }
            content.addSubview(half)
        }
        let w = galleryWindow(content, title: "Rıhtım · widget gallery")
        w.setFrameTopLeftPoint(NSPoint(x: 0, y: (NSScreen.main?.visibleFrame.maxY ?? height)))
        return w
    }

    // MARK: Details

    private static func detailWindow(appearance: NSAppearance, name: String) -> NSWindow {
        var panels: [(String, NSView)] = []
        for e in entries {
            guard let w = make(e) as? WidgetDetailProviding, let v = w.makeDetailView() else { continue }
            panels.append((e.title, v))
        }
        let gap: CGFloat = 16
        let maxRowW: CGFloat = 1240
        // Flow layout, top-left first.
        var rows: [[(String, NSView)]] = [[]]
        var rowW: CGFloat = gap
        for p in panels {
            let pw = p.1.fittingSize.width
            if rowW + pw + gap > maxRowW, !(rows.last?.isEmpty ?? true) { rows.append([]); rowW = gap }
            rows[rows.count - 1].append(p)
            rowW += pw + gap
        }
        let rowHeights = rows.map { ($0.map { $0.1.fittingSize.height }.max() ?? 0) + 22 }
        let totalH = rowHeights.reduce(gap, { $0 + $1 + gap })
        let totalW = rows.map { $0.reduce(gap) { $0 + $1.1.fittingSize.width + gap } }.max() ?? 400
        let content = NSView(frame: NSRect(x: 0, y: 0, width: totalW, height: totalH))
        content.appearance = appearance
        content.wantsLayer = true
        let bg = NSView(frame: content.bounds)
        bg.wantsLayer = true
        bg.layer?.backgroundColor = (appearance.name == .darkAqua ? NSColor(white: 0.10, alpha: 1) : NSColor(white: 0.86, alpha: 1)).cgColor
        bg.autoresizingMask = [.width, .height]
        content.addSubview(bg)
        var y = totalH - gap
        for (ri, row) in rows.enumerated() {
            var x = gap
            for (title, v) in row {
                let size = v.fittingSize
                let cap = label(title, size: 10, weight: .semibold)
                cap.textColor = .secondaryLabelColor
                cap.frame = NSRect(x: x + 2, y: y - 14, width: size.width, height: 14)
                content.addSubview(cap)
                let box = NSView(frame: NSRect(x: x, y: y - 20 - size.height, width: size.width, height: size.height))
                box.wantsLayer = true
                box.layer?.cornerRadius = Theme.panelCornerRadius
                box.layer?.cornerCurve = .continuous
                box.layer?.masksToBounds = true
                let pbg = Theme.makePanelBackground()
                pbg.frame = box.bounds
                pbg.autoresizingMask = [.width, .height]
                box.addSubview(pbg)
                v.frame = box.bounds
                v.autoresizingMask = [.width, .height]
                box.addSubview(v)
                content.addSubview(box)
                x += size.width + gap
            }
            y -= rowHeights[ri] + gap
        }
        let w = galleryWindow(content, title: "Rıhtım · \(name)")
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        w.setFrameOrigin(NSPoint(x: vf.minX + (name.hasSuffix("dark") ? 40 : 20), y: vf.minY + (name.hasSuffix("dark") ? 0 : 20)))
        return w
    }

    // MARK: Helpers

    private static func galleryWindow(_ content: NSView, title: String) -> NSWindow {
        // Borderless: never constrained to the screen, so tall galleries still capture whole.
        let w = NSWindow(contentRect: content.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        w.contentView = content
        w.backgroundColor = .windowBackgroundColor
        w.hasShadow = true
        return w
    }

    private static func label(_ s: String, size: CGFloat, weight: NSFont.Weight) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = .labelColor
        return l
    }
}
#endif
