import AppKit

/// Size rules for one dock. Everything along the dock's long axis is "along",
/// perpendicular to it is "cross". Pure value type, no AppKit state.
struct DockMetrics: Equatable {
    let edge: DockEdge
    var icon: CGFloat
    let labels: Bool
    let magnify: Bool

    static let edgeGap: CGFloat = 4        // dock floats this far off the screen edge
    static let crossPad: CGFloat = 4       // inside the background, around the cells
    static let alongPad: CGFloat = 6       // inside the background, at both ends
    static let screenMargin: CGFloat = 6   // keep the dock this far from the screen corners
    static let maxScale: CGFloat = 1.7     // magnification peak
    static let labelHeight: CGFloat = 15
    static let separatorAlong: CGFloat = 13
    static let searchAlong: CGFloat = 26

    /// Length of the drop area an empty dock shows.
    static func emptyDropAlong(_ m: DockMetrics) -> CGFloat { max(m.itemAlong * 2.2, 130) }

    var vertical: Bool { edge.isVertical }

    /// Label box width (also the minimum cell width for horizontal docks).
    var labelWidth: CGFloat { max(icon + 22, 76) }

    /// Cell size perpendicular to the dock (unmagnified).
    var cellCross: CGFloat {
        vertical ? (labels ? labelWidth : icon + 10) : icon + 9 + (labels ? DockMetrics.labelHeight : 0)
    }

    /// Item cell size along the dock (unmagnified).
    var itemAlong: CGFloat {
        vertical ? icon + 8 + (labels ? DockMetrics.labelHeight : 0) : (labels ? labelWidth : icon + 8)
    }

    /// Background thickness.
    var thickness: CGFloat { cellCross + 2 * DockMetrics.crossPad }

    /// Distance from the cell's edge-side border to the icon (vertical docks).
    var iconInset: CGFloat { vertical ? (cellCross - icon) / 2 : 0 }

    /// Extra outward room magnified icons need.
    var magnifyCrossExtra: CGFloat { magnify ? (DockMetrics.maxScale - 1) * icon : 0 }

    func baseAlong(_ kind: DockCellKind) -> CGFloat {
        switch kind {
        case .search: return DockMetrics.searchAlong
        case .running: return itemAlong
        case .item(let k): return (k == .separator || k == .runningApps) ? DockMetrics.separatorAlong : itemAlong
        }
    }

    /// Bell-shaped scale for an icon whose centre is `d` points from the pointer.
    func scale(distance d: CGFloat) -> CGFloat {
        let radius = max(icon * 3.2, 150)
        guard magnify, d < radius else { return 1 }
        return 1 + (DockMetrics.maxScale - 1) * (cos(.pi * d / radius) + 1) / 2
    }
}

enum DockCellKind: Equatable {
    case search
    case item(ItemKind)
    /// One app of a `.runningApps` section (not an item of its own).
    case running

    var magnifies: Bool {
        switch self {
        case .search: return false
        case .running: return true
        case .item(let k): return k != .separator && k != .runningApps
        }
    }

    /// Thin divider line (a separator, or the start of the open-apps section).
    var isDivider: Bool { self == .item(.separator) || self == .item(.runningApps) }
}

/// One-dimensional result of a layout pass: where each cell starts along the dock
/// (`u`, measured from the dock's start end: top for vertical docks, left for horizontal),
/// how long it is and how big its icon is.
struct AlongLayout {
    var starts: [CGFloat] = []
    var lengths: [CGFloat] = []
    var iconSizes: [CGFloat] = []
    /// Background extent along the dock in `u`.
    var bgStart: CGFloat = 0
    var bgEnd: CGFloat = 0
}

enum DockLayoutEngine {
    struct Gap { var index: Int; var length: CGFloat }

    /// - Parameters:
    ///   - available: usable length along the edge.
    ///   - position: 0...1 along the edge.
    ///   - focus: pointer position in `u` for magnification (nil = no magnification).
    ///   - gap: an empty slot inserted before cell `index` (drag & drop).
    ///   - collapsed: cell index shrunk to zero (item being dragged).
    static func layout(kinds: [DockCellKind], metrics m: DockMetrics, available: CGFloat, position: CGFloat,
                       focus: CGFloat? = nil, gap: Gap? = nil, collapsed: Int? = nil) -> AlongLayout {
        let base: [CGFloat] = kinds.enumerated().map { i, k in i == collapsed ? 0 : m.baseAlong(k) }
        var gapBefore = [CGFloat](repeating: 0, count: kinds.count + 1)
        if let gap { gapBefore[max(0, min(kinds.count, gap.index))] = gap.length }
        // An empty dock keeps a drop area ("Buraya sürükle") so it is easy to hit with a drag.
        if !kinds.contains(where: { if case .item = $0 { return true }; return false }) {
            gapBefore[kinds.count] += DockMetrics.emptyDropAlong(m)
        }

        let content = base.reduce(0, +) + gapBefore.reduce(0, +)
        let length = content + 2 * DockMetrics.alongPad
        let bgLen = min(length, available)
        let bgStart = (available - bgLen) * max(0, min(1, position))

        var out = AlongLayout()
        out.iconSizes = kinds.map { _ in m.icon }
        var u = bgStart + DockMetrics.alongPad
        var baseStarts: [CGFloat] = []
        for i in kinds.indices {
            u += gapBefore[i]
            baseStarts.append(u)
            u += base[i]
        }
        out.starts = baseStarts
        out.lengths = base
        out.bgStart = bgStart
        out.bgEnd = bgStart + bgLen

        guard let f = focus, m.magnify, length <= available, !kinds.isEmpty else { return out }

        // Magnify: grow icons near the pointer, then shift so the point under the pointer stays put.
        var lengths = base
        var sizes = out.iconSizes
        for i in kinds.indices where kinds[i].magnifies && i != collapsed {
            let c = baseStarts[i] + base[i] / 2
            let s = m.icon * m.scale(distance: abs(f - c))
            sizes[i] = s
            lengths[i] = base[i] + (s - m.icon)
        }
        var starts: [CGFloat] = []
        var v: CGFloat = 0
        for i in kinds.indices {
            v += gapBefore[i]
            starts.append(v)
            v += lengths[i]
        }
        let total = v + gapBefore[kinds.count]
        // Map the pointer into the new layout.
        var mapped: CGFloat
        if let k = kinds.indices.last(where: { baseStarts[$0] <= f }) {
            let within = f - baseStarts[k]
            if within <= base[k] {
                mapped = starts[k] + (base[k] > 0 ? within / base[k] * lengths[k] : 0)
            } else {
                mapped = starts[k] + lengths[k] + (within - base[k])
            }
        } else {
            mapped = starts[0] - (baseStarts[0] - f)
        }
        let shift = f - mapped
        out.starts = starts.map { $0 + shift }
        out.lengths = lengths
        out.iconSizes = sizes
        out.bgStart = shift - DockMetrics.alongPad
        out.bgEnd = shift + total + DockMetrics.alongPad
        return out
    }

    /// Magnification needs the whole row on screen (a scrolling row can't grow), so a dock that is only a
    /// little too long gets smaller icons, like the macOS Dock. Too long even for that: full size, scrolling.
    static func fitted(_ wanted: DockMetrics, kinds: [DockCellKind], available: CGFloat) -> DockMetrics {
        guard wanted.magnify else { return wanted }
        var m = wanted
        while m.icon >= max(24, wanted.icon * 0.6) {
            let L = layout(kinds: kinds, metrics: m, available: 1_000_000, position: 0)
            if L.bgEnd - L.bgStart + maxGrowth(kinds: kinds, metrics: m, available: 1_000_000) <= available { return m }
            m.icon -= 1
        }
        return wanted
    }

    /// Largest growth magnification can cause (used to size the panel).
    static func maxGrowth(kinds: [DockCellKind], metrics m: DockMetrics, available: CGFloat) -> CGFloat {
        guard m.magnify else { return 0 }
        let base = layout(kinds: kinds, metrics: m, available: available, position: 0)
        let baseLen = base.bgEnd - base.bgStart
        var best: CGFloat = 0
        for i in kinds.indices {
            let f = base.starts[i] + base.lengths[i] / 2
            let l = layout(kinds: kinds, metrics: m, available: 1_000_000, position: 0, focus: f)
            best = max(best, (l.bgEnd - l.bgStart) - baseLen)
        }
        return best
    }
}

/// Where a dock sits on its screen, all in global (Cocoa) screen coordinates.
struct DockGeometry {
    var metrics: DockMetrics
    var screenFrame: NSRect
    var visibleFrame: NSRect
    /// Usable along-range (screen coordinates on the along axis: x for horizontal, y for vertical).
    var alongMin: CGFloat
    var alongMax: CGFloat
    var available: CGFloat { alongMax - alongMin }
    /// Panel frame (includes the gap to the edge and room for magnification / drop gaps).
    var panelFrame: NSRect
    /// Unmagnified background rect.
    var bgFrame: NSRect
    var overflow: Bool
    var hotZone: NSRect
    var triggerFrame: NSRect
    /// Smallest panel that still fits the background plus magnification (an existing larger panel
    /// may be kept so content changes animate instead of jumping).
    var minPanelFrame: NSRect
    /// The edge is shared with the menu bar or the macOS Dock: no trigger window there (it would
    /// swallow their clicks); a pointer watcher looks at the band instead while the dock is hidden.
    var triggerUsesWatcher: Bool

    /// Pointer keeps a shown dock out: over the dock, or anywhere on its trigger (otherwise a pointer
    /// resting on the trigger past the dock's end would slide it in, hide it, and slide it in again).
    func keepsOpen(_ p: NSPoint) -> Bool {
        hotZone.contains(p) || triggerFrame.insetBy(dx: -2, dy: -2).contains(p)
    }

    /// `u` (distance from the dock's start end) → along-axis screen coordinate.
    func screenAlong(_ u: CGFloat) -> CGFloat { metrics.vertical ? alongMax - u : alongMin + u }

    static func compute(metrics wanted: DockMetrics, kinds: [DockCellKind], screen: NSScreen, position: CGFloat) -> DockGeometry {
        let sf = screen.frame
        let vf = screen.visibleFrame
        let margin = DockMetrics.screenMargin
        let m = DockLayoutEngine.fitted(wanted, kinds: kinds, available: (wanted.vertical ? vf.height : vf.width) - 2 * margin)
        let alongMin = (m.vertical ? vf.minY : vf.minX) + margin
        let alongMax = (m.vertical ? vf.maxY : vf.maxX) - margin
        let available = max(0, alongMax - alongMin)

        let base = DockLayoutEngine.layout(kinds: kinds, metrics: m, available: available, position: position)
        // `base` is capped to `available`, so the real length needs a layout without that limit.
        let full = DockLayoutEngine.layout(kinds: kinds, metrics: m, available: 1_000_000, position: 0)
        let overflow = full.bgEnd - full.bgStart > available + 0.5
        let growth = overflow ? 0 : DockLayoutEngine.maxGrowth(kinds: kinds, metrics: m, available: available)
        let room = max(growth, m.itemAlong) + 4

        // Along range of the background in screen coordinates.
        let a0 = m.vertical ? alongMax - base.bgEnd : alongMin + base.bgStart
        let a1 = m.vertical ? alongMax - base.bgStart : alongMin + base.bgEnd
        let pa0 = max(alongMin - margin, a0 - room)
        let pa1 = min(alongMax + margin, a1 + room)

        let t = m.thickness
        let gap = DockMetrics.edgeGap
        let extra = max(m.magnifyCrossExtra, m.icon * 0.45) + 2  // magnified icons / launch bounce
        var bg = NSRect.zero, panel = NSRect.zero, hot = NSRect.zero, trig = NSRect.zero
        let tol: CGFloat = 4
        let hotExtra = m.magnify ? m.magnifyCrossExtra * 0.6 : 0
        let trigThick: CGFloat = 2
        // Trigger span, kept inside the visible frame (not over the menu bar or the macOS Dock) and
        // `cornerInset` away from every corner, so triggers of adjacent edges never overlap and hot
        // corners keep working. Edges with their own strip window use the whole edge (the pointer
        // may reach it anywhere); edges shared with the menu bar / macOS Dock keep the dock's span
        // ± 40 so normal menu-bar use doesn't slide the dock in.
        let watcher = m.edge == .top || m.edge == DockScreens.nativeDockEdge
        let cornerInset: CGFloat = 20
        let lo = m.vertical ? max(vf.minY, sf.minY + cornerInset) : max(vf.minX, sf.minX + cornerInset)
        let hi = m.vertical ? min(vf.maxY, sf.maxY - cornerInset) : min(vf.maxX, sf.maxX - cornerInset)
        let tA0 = watcher ? min(max(lo, a0 - 40), hi) : lo
        let tA1 = watcher ? max(min(hi, a1 + 40), tA0) : max(hi, lo)
        switch m.edge {
        case .left:
            bg = NSRect(x: vf.minX + gap, y: a0, width: t, height: a1 - a0)
            panel = NSRect(x: vf.minX, y: pa0, width: gap + t + extra, height: pa1 - pa0)
            hot = NSRect(x: sf.minX - 2, y: a0 - tol, width: bg.maxX - sf.minX + 2 + tol + hotExtra, height: a1 - a0 + 2 * tol)
            trig = NSRect(x: sf.minX, y: tA0, width: trigThick, height: tA1 - tA0)
        case .right:
            bg = NSRect(x: vf.maxX - gap - t, y: a0, width: t, height: a1 - a0)
            let w = gap + t + extra
            panel = NSRect(x: vf.maxX - w, y: pa0, width: w, height: pa1 - pa0)
            let hx = bg.minX - tol - hotExtra
            hot = NSRect(x: hx, y: a0 - tol, width: sf.maxX + 2 - hx, height: a1 - a0 + 2 * tol)
            trig = NSRect(x: sf.maxX - trigThick, y: tA0, width: trigThick, height: tA1 - tA0)
        case .bottom:
            bg = NSRect(x: a0, y: vf.minY + gap, width: a1 - a0, height: t)
            panel = NSRect(x: pa0, y: vf.minY, width: pa1 - pa0, height: gap + t + extra)
            hot = NSRect(x: a0 - tol, y: sf.minY - 2, width: a1 - a0 + 2 * tol, height: bg.maxY - sf.minY + 2 + tol + hotExtra)
            trig = NSRect(x: tA0, y: sf.minY, width: tA1 - tA0, height: trigThick)
        case .top:
            bg = NSRect(x: a0, y: vf.maxY - gap - t, width: a1 - a0, height: t)
            let h = gap + t + extra
            panel = NSRect(x: pa0, y: vf.maxY - h, width: pa1 - pa0, height: h)
            let hy = bg.minY - tol - hotExtra
            hot = NSRect(x: a0 - tol, y: hy, width: a1 - a0 + 2 * tol, height: sf.maxY + 2 - hy)
            trig = NSRect(x: tA0, y: sf.maxY - trigThick, width: tA1 - tA0, height: trigThick)
        }
        // Minimal panel: background ± magnification growth along the dock, same cross extent.
        let need = growth + 2
        var minPanel = panel
        if m.vertical { minPanel.origin.y = a0 - need; minPanel.size.height = a1 - a0 + 2 * need }
        else { minPanel.origin.x = a0 - need; minPanel.size.width = a1 - a0 + 2 * need }
        return DockGeometry(metrics: m, screenFrame: sf, visibleFrame: vf, alongMin: alongMin, alongMax: alongMax,
                            panelFrame: panel.integral, bgFrame: bg, overflow: overflow, hotZone: hot, triggerFrame: trig,
                            minPanelFrame: minPanel, triggerUsesWatcher: watcher)
    }
}
