import AppKit

/// Test hooks, only active for isolated runs (RIHTIM_CONFIG_DIR set). Drive the same code paths
/// as real events without touching the user's mouse:
///
///   com.rihtim.debug.reveal / .hide / .toggle / .simulateWake / .simulateScreenChange
///   com.rihtim.debug.dump                 log every dock's state (also written to <config>/dock-state.txt)
///   com.rihtim.debug.pin / .unpin         keep docks visible / back to normal auto-hide
///   com.rihtim.debug.hold  object "1"/"0" DockManager.holdOpen
///   com.rihtim.debug.hover object "0.5"   magnify at that fraction of the first dock (screenshots)
///   com.rihtim.debug.set   object "key=value[,key=value]" edits the first dock / settings:
///       edge=left|right|top|bottom, iconSize=N, position=F, autoHide=0|1, labels=0|1,
///       magnification=0|1, hideInFullscreen=0|1, screen=<id|main>, enabled=0|1,
///       motion=fast|standard|slow, hotKeyAutoHide=N, badges=0|1
///
/// 1.1 hooks (`<edge>` picks the dock on that edge, default: the first dock in the config):
///   .addWidget  "<type>[@edge]"     .addGroup "[edge]"     .addRunning "[edge]"
///   .widgetOption "key=value[@edge]"  set an option on that dock's first widget (update(spec:))
///   .activate  "<edge>:<cell index>" same path as a click (widget click, group panel, app…)
///   .menu      "<edge>:<cell index>" writes the context menu titles to <config>/dock-menu.txt
///   .removeAt  "<edge>:<cell index>"  .closeGroup
///   .dumpLayout                     state + every cell (kind, name, screen rect, badge, widget)
enum DockDebug {
    private static var observer: DebugObserver?

    static func installIfNeeded() {
        guard let dir = ProcessInfo.processInfo.environment["RIHTIM_CONFIG_DIR"], !dir.isEmpty, observer == nil else { return }
        let o = DebugObserver()
        observer = o
        let names = ["reveal", "hide", "toggle", "simulateWake", "simulateScreenChange", "dump", "pin", "unpin", "hold", "hover", "set", "fullscreenCheck", "preset",
                     "addWidget", "addGroup", "addRunning", "widgetOption", "activate", "menu", "removeAt", "closeGroup", "dumpLayout"]
        for n in names {
            DistributedNotificationCenter.default().addObserver(o, selector: #selector(DebugObserver.handle(_:)),
                                                                name: Notification.Name("com.rihtim.debug." + n),
                                                                object: nil, suspensionBehavior: .deliverImmediately)
        }
        NSLog("Rıhtım: dock debug hooks active")
        #if DEV
        if ProcessInfo.processInfo.environment["RIHTIM_DOCK_SELFTEST"] != nil { DockSelfTest.run() }
        #endif
    }

    static func handle(_ name: String, _ arg: String?) {
        let m = DockManager.shared
        let docks = m.controllers.values.sorted { $0.def.name < $1.def.name }
        switch name {
        case "reveal": docks.forEach { $0.reveal() }
        case "hide": docks.forEach { $0.hide() }
        case "toggle": m.toggleAll()
        case "simulateWake": m.wake()
        case "simulateScreenChange": m.screensChanged()
        case "fullscreenCheck": m.checkFullscreen()
        case "pin": m.pinVisibleForDebug()
        case "unpin": m.unpinForDebug()
        case "hold": m.holdOpen(arg == "1")
        case "hover":
            let parts = (arg ?? "").split(separator: ":").map(String.init)
            let c = parts.count == 2 ? controller(edge: parts[0]) : docks.first
            if let c, let f = Double(parts.last ?? "") { c.view.debugHover(fraction: CGFloat(f)) }
        case "set": applySet(arg ?? "")
        case "preset": if let p = EdgePreset(rawValue: arg ?? "") { p.apply() }
        case "addWidget":
            let parts = (arg ?? "").split(separator: "@").map(String.init)
            if let t = WidgetType(rawValue: parts.first ?? "") { addItem(DockItem(widget: WidgetSpec(type: t)), edge: parts.dropFirst().first) }
        case "addGroup":
            let kids = ["Calculator", "Chess", "Notes", "Stickies", "TextEdit"].map {
                DockItem(kind: .app, url: URL(fileURLWithPath: "/System/Applications/\($0).app"))
            }
            addItem(DockItem(groupNamed: "Araçlar", children: kids), edge: arg)
        case "addRunning": addItem(DockItem(kind: .runningApps), edge: arg)
        case "widgetOption":
            let parts = (arg ?? "").split(separator: "@").map(String.init)
            let kv = (parts.first ?? "").split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, let c = controller(edge: parts.dropFirst().first) {
                let id = c.def.id
                ConfigStore.shared.updateDock(id) { d in
                    if let i = d.items.firstIndex(where: { $0.kind == .widget }) { d.items[i].widget?.options[kv[0]] = kv[1] }
                }
            }
        case "activate": if let (c, cell) = cellRef(arg) { c.activate(cell) }
        case "menu":
            if let (c, cell) = cellRef(arg) {
                let titles = c.buildMenu(for: cell).items.map { $0.isSeparatorItem ? "---" : ($0.isAlternate ? "  (⌥) " : "") + $0.title }
                let url = ConfigStore.shared.directory.appendingPathComponent("dock-menu.txt")
                try? (titles.joined(separator: "\n") + "\n").data(using: .utf8)?.write(to: url)
            }
        case "removeAt":
            if let (c, cell) = cellRef(arg), let id = cell.itemID { c.remove(id) }
        case "closeGroup": GroupPanelController.shared.close()
        case "dumpLayout": break
        default: break
        }
        // Report after animations settle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { dump(tag: name) }
    }

    private static func controller(edge: String?) -> DockController? {
        let m = DockManager.shared
        if let e = edge.flatMap(DockEdge.init(rawValue:)), let c = m.controllers.values.first(where: { $0.def.edge == e }) { return c }
        let firstID = ConfigStore.shared.settings.docks.first(where: \.enabled)?.id
        return firstID.flatMap { m.controllers[$0] }
    }

    private static func cellRef(_ arg: String?) -> (DockController, DockItemCell)? {
        let parts = (arg ?? "").split(separator: ":").map(String.init)
        guard parts.count == 2, let c = controller(edge: parts[0]), let i = Int(parts[1]), c.view.cells.indices.contains(i) else { return nil }
        return (c, c.view.cells[i])
    }

    private static func addItem(_ item: DockItem, edge: String?) {
        guard let c = controller(edge: edge) else { return }
        let id = c.def.id
        let idx = DockController.tailIndex(c.def.items)
        ConfigStore.shared.updateDock(id) { $0.items.insert(item, at: min(idx, $0.items.count)) }
    }

    static func dump(tag: String) {
        var report = DockManager.shared.debugReport()
        report += "\n  debugWidget teardowns=\(DockDebugWidget.teardowns)"
        for c in DockManager.shared.controllers.values.sorted(by: { $0.def.name < $1.def.name }) {
            report += "\n  -- \(c.def.name) (\(c.def.edge.rawValue))\n" + c.view.debugLayout()
        }
        NSLog("[\(tag)] \(report)")
        let url = ConfigStore.shared.directory.appendingPathComponent("dock-state.txt")
        try? "[\(tag)] \(report)\n".data(using: .utf8)?.write(to: url)
    }

    private static func applySet(_ spec: String) {
        guard let first = ConfigStore.shared.settings.docks.first else { return }
        let pairs = spec.split(separator: ",").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
        // Parsed before update {} (nothing inside the closure may read settings).
        ConfigStore.shared.update { s in
            guard let i = s.docks.firstIndex(where: { $0.id == first.id }) else { return }
            for p in pairs where p.count == 2 {
                let v = p[1]
                switch p[0] {
                case "edge": if let e = DockEdge(rawValue: v) { s.docks[i].edge = e }
                case "iconSize": if let d = Double(v) { s.docks[i].iconSize = d }
                case "position": if let d = Double(v) { s.docks[i].position = d }
                case "autoHide": s.docks[i].autoHide = v == "1"
                case "hideInFullscreen": s.docks[i].hideInFullscreen = v == "1"
                case "enabled": s.docks[i].enabled = v == "1"
                case "screen": s.docks[i].screenID = v == "main" ? nil : v
                case "labels": s.showLabels = v == "1"
                case "magnification": s.magnification = v == "1"
                case "motion": if let m = MotionSpeed(rawValue: v) { s.motionSpeed = m }
                case "hotKeyAutoHide": if let d = Double(v) { s.hotKeyAutoHideAfter = d }
                case "badges": s.showBadges = v == "1"
                default: break
                }
            }
        }
    }
}

private final class DebugObserver: NSObject {
    @objc func handle(_ n: Notification) {
        let name = n.name.rawValue.replacingOccurrences(of: "com.rihtim.debug.", with: "")
        let arg = n.object as? String
        DispatchQueue.main.async { DockDebug.handle(name, arg) }
    }
}
