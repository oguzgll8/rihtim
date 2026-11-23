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
///       magnification=0|1, hideInFullscreen=0|1, screen=<id|main>, enabled=0|1
enum DockDebug {
    private static var observer: DebugObserver?

    static func installIfNeeded() {
        guard let dir = ProcessInfo.processInfo.environment["RIHTIM_CONFIG_DIR"], !dir.isEmpty, observer == nil else { return }
        let o = DebugObserver()
        observer = o
        let names = ["reveal", "hide", "toggle", "simulateWake", "simulateScreenChange", "dump", "pin", "unpin", "hold", "hover", "set", "fullscreenCheck", "preset"]
        for n in names {
            DistributedNotificationCenter.default().addObserver(o, selector: #selector(DebugObserver.handle(_:)),
                                                                name: Notification.Name("com.rihtim.debug." + n),
                                                                object: nil, suspensionBehavior: .deliverImmediately)
        }
        NSLog("Rıhtım: dock debug hooks active")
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
            if let c = docks.first, let f = Double(arg ?? "") { c.view.debugHover(fraction: CGFloat(f)) }
        case "set": applySet(arg ?? "")
        case "preset": if let p = EdgePreset(rawValue: arg ?? "") { p.apply() }
        default: break
        }
        // Report after animations settle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { dump(tag: name) }
    }

    static func dump(tag: String) {
        let report = DockManager.shared.debugReport()
        NSLog("[\(tag)] \(report)")
        let url = ConfigStore.shared.directory.appendingPathComponent("dock-state.txt")
        try? "[\(tag)] \(report)\n".data(using: .utf8)?.write(to: url)
    }

    private static func applySet(_ spec: String) {
        guard let first = ConfigStore.shared.settings.docks.first else { return }
        let pairs = spec.split(separator: ",").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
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
