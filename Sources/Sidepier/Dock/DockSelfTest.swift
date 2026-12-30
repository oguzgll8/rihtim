#if DEV
import AppKit

/// Developer build only (-D DEV) and only for isolated runs: RIHTIM_CONFIG_DIR, RIHTIM_TEST_DESKTOP and
/// RIHTIM_TEST_STORE set, plus RIHTIM_DOCK_SELFTEST = 1 | keys (`keys` also takes the real keyboard focus
/// for about a second). Prints one line per check and quits.
enum DockSelfTest {
    private static var failures = 0

    static func run() {
        guard DesktopTidy.testDir("RIHTIM_TEST_STORE") != nil, DesktopTidy.testDir("RIHTIM_TEST_DESKTOP") != nil else { return }
        // A timer, not a dispatch block: the test waits in nested run loops, which must still drain the main queue.
        let t = Timer(timeInterval: 0.6, repeats: false) { _ in
            rules(); keys(); model(); live(); shelf(); drops(); profiles()
            if ProcessInfo.processInfo.environment["RIHTIM_DOCK_SELFTEST"] == "keys" { keyboard() }
            print("DOCKTEST done, failures: \(failures)")
            fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.add(t, forMode: .common)
    }

    private static func check(_ name: String, _ ok: Bool, _ info: @autoclosure () -> String = "") {
        if !ok { failures += 1 }
        print("DOCKTEST \(ok ? "ok  " : "FAIL") \(name)\(ok ? "" : " — " + info())")
        fflush(stdout)
    }

    /// Picture of one of our own windows, next to the test's config.
    private static func shot(_ w: NSWindow, _ name: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", ConfigStore.shared.directory.appendingPathComponent(name + ".png").path]
        try? p.run()
        p.waitUntilExit()
    }

    private static func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    // MARK: Pure

    private static func rules() {
        let z = [DockDragRules.Zone(rect: NSRect(x: 0, y: 100, width: 80, height: 400), margin: 80)]
        check("near the dock is not away", !DockDragRules.isAway(NSPoint(x: 150, y: 300), from: z))
        check("beyond the margin is away", DockDragRules.isAway(NSPoint(x: 161, y: 300), from: z))
        check("corner distance is diagonal", DockDragRules.isAway(NSPoint(x: 140, y: 560), from: z))
        for icon in stride(from: CGFloat(24), through: 128, by: 8) where DockDragRules.awayDistance(icon: icon) <= icon * 0.7 + 2 {
            check("away distance beats the panel, icon \(icon)", false)
        }
        check("away + nothing accepts → removed", DockDragRules.removes(accepted: false, away: true, stored: false, cancelled: false))
        check("Esc → kept", !DockDragRules.removes(accepted: false, away: true, stored: false, cancelled: true))
        check("stored file → kept", !DockDragRules.removes(accepted: false, away: true, stored: true, cancelled: false))
        check("accepted by a dock → kept", !DockDragRules.removes(accepted: true, away: true, stored: false, cancelled: false))
        check("autoscroll", DockDragRules.autoScroll(at: 0, length: 400, zone: 40) == -1 && DockDragRules.autoScroll(at: 200, length: 400, zone: 40) == 0
            && DockDragRules.autoScroll(at: 380, length: 400, zone: 40) == 0.5)
    }

    private static func keys() {
        func a(_ k: UInt16, _ c: String = "", _ f: NSEvent.ModifierFlags = [], v: Bool = true) -> DockKeys.Action? {
            DockKeys.action(keyCode: k, characters: c, flags: f, vertical: v)
        }
        check("arrows follow the dock", a(125) == .step(1) && a(126) == .step(-1) && a(124) == nil && a(124, v: false) == .step(1) && a(125, v: false) == nil)
        check("other keys", a(36) == .open && a(51) == .remove && a(53) == .close && a(48) == .switchDock(1) && a(48, "", .shift) == .switchDock(-1)
            && a(6, "z", .command) == .undo && a(12, "q", .command) == nil && a(35, "p") == .jump("p"))
        let sel = [true, true, false, true]
        check("step skips dividers", DockKeys.step(sel, from: 1, by: 1) == 3 && DockKeys.step(sel, from: 3, by: 1) == 3 && DockKeys.step(sel, from: 0, by: -1) == 0)
        let names = ["Ara", "İş", "", "ışık", "Çizim"], all = [true, true, false, true, true]
        check("letter jump, Turkish letters", DockKeys.jump(names, all, from: 0, to: "i") == 1 && DockKeys.jump(names, all, from: 1, to: "I") == 3
            && DockKeys.jump(names, all, from: 3, to: "ı") == 1 && DockKeys.jump(names, all, from: 0, to: "c") == 4 && DockKeys.jump(names, all, from: 0, to: "x") == nil)
    }

    private static func model() {
        var s = AppSettings()
        let a = DockItem(kind: .app), b = DockItem(kind: .separator), c = DockItem(kind: .shelf), k = DockItem(kind: .app), k2 = DockItem(kind: .app)
        let g = DockItem(groupNamed: "G", children: [k, k2])
        s.docks = [DockDef(name: "1", items: [a, b, c]), DockDef(name: "2", items: [g, DockItem(kind: .shelf)])]
        let d1 = s.docks[0].id, d2 = s.docks[1].id
        func ids(_ i: Int) -> [UUID] { s.docks[i].items.map(\.id) }

        let before = s.docks.map(\.items)
        let p1 = s.removeItem(b.id)!
        let e1 = DockUndo.Entry(place: p1, rest: ids(0))
        let e2 = DockUndo.Entry(place: s.removeItem(a.id)!, rest: ids(0))
        DockUndo.restore(e2, in: &s); DockUndo.restore(e1, in: &s)
        check("two removals undone in reverse", s.docks.map(\.items) == before)
        var changed = s
        let e = DockUndo.Entry(place: changed.removeItem(a.id)!, rest: changed.docks[0].items.map(\.id))
        changed.docks[0].items.insert(DockItem(kind: .app), at: 0)
        DockUndo.restore(e, in: &changed)
        check("dock changed → back at the end", changed.docks[0].items.last?.id == a.id)
        check("already back → nothing to undo", !DockUndo.canRestore(e.place, in: changed))

        let gp = s.removeItem(k.id)!
        check("removed from the group", gp.groupID == g.id && s.docks[1].items[0].children?.map(\.id) == [k2.id])
        DockUndo.restore(DockUndo.Entry(place: gp, rest: [k2.id]), in: &s)
        check("back into the group, same place", s.docks[1].items[0].children?.map(\.id) == [k.id, k2.id])
        check("group child → dock", s.moveItem(k.id, toDock: d1, index: 1) && ids(0) == [a.id, k.id, b.id, c.id] && s.docks[1].items[0].children?.count == 1)
        check("second shelf refused", !s.moveItem(c.id, toDock: d2, index: 0))
        check("dock → dock", s.moveItem(a.id, toDock: d2, index: 99) && ids(1).last == a.id && !ids(0).contains(a.id))
        check("same dock reorder", s.moveItem(b.id, toDock: d1, index: 0) && ids(0) == [b.id, k.id, c.id])
        let gone = s.removeItem(b.id)!
        s.docks.removeFirst()
        check("dock gone → nothing to undo", !DockUndo.canRestore(gone, in: s))
    }

    // MARK: Live docks

    private static let m = DockManager.shared
    private static var docks: [DockDef] { ConfigStore.shared.settings.docks }
    private static func dock(_ i: Int) -> DockController { m.controllers[docks[i].id]! }
    private static func app(_ n: String) -> DockItem { DockItem(kind: .app, url: URL(fileURLWithPath: "/System/Applications/\(n).app")) }

    /// The part of a drag AppKit calls back for, without the user's mouse.
    @discardableResult
    private static func drag(_ c: DockController, cell i: Int, to p: NSPoint, cancelled: Bool = false) -> (away: Bool, removed: Bool) {
        let cell = c.view.cells[i]
        c.view.startDrag(cellIndex: i)
        let d = DockDragOut.prepare(item: cell.item!, image: cell.dragImage())
        c.view.dragMoved(to: p)
        return (d.away, c.view.dragEnded(at: p, operation: [], cancelled: cancelled))
    }

    private static func holdsAreFree(_ what: String) {
        wait(0.05)
        check("no hold left after \(what)", m.controllers.values.allSatisfy { !$0.isHeld }, m.debugReport())
    }

    private static func live() {
        let store = DesktopTidy.storeURL.appendingPathComponent("dosya.txt")
        try? FileManager.default.createDirectory(at: DesktopTidy.storeURL, withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: store)
        var left = DockDef(name: "Sol", edge: .left, items: [
            app("Calculator"), DockItem(kind: .separator), DockItem(widget: WidgetSpec(type: .battery)),
            DockItem(groupNamed: "Araçlar", children: [app("Chess"), app("Notes"), app("Stickies")]),
            DockItem(kind: .file, url: store), DockItem(kind: .runningApps), DockItem(kind: .shelf)])
        left.items[0].customName = "Hesap"
        let right = DockDef(name: "Sağ", edge: .right, items: [app("TextEdit")])
        ConfigStore.shared.update { $0.docks = [left, right]; $0.hideDelay = 0.2 }
        for c in m.controllers.values { c.reveal(animated: false) }
        wait(0.3)
        let sf = NSScreen.screens[0].frame, away = NSPoint(x: sf.midX, y: sf.midY)
        let c = dock(0), ids = left.items.map(\.id)
        func index(_ k: ItemKind) -> Int { c.view.cells.firstIndex { $0.kind == .item(k) }! }

        let near = NSPoint(x: c.geometry!.bgFrame.maxX + 30, y: sf.midY)
        c.reveal(animated: false)
        var r = drag(c, cell: 1, to: near)
        check("let go near the dock → stays", !r.away && !r.removed && docks[0].items.map(\.id) == ids)
        r = drag(c, cell: 1, to: away, cancelled: true)
        check("Esc far away → stays", r.away && !r.removed && docks[0].items.map(\.id) == ids)
        r = drag(c, cell: index(.file), to: away)
        check("file from ~/Sidepier far away → stays", !r.away && !r.removed && docks[0].items.map(\.id) == ids)
        holdsAreFree("kept drags")

        for kind in [ItemKind.app, .separator, .widget, .group, .runningApps, .shelf] {
            c.reveal(animated: false)
            r = drag(c, cell: index(kind), to: away)
            let gone = docks[0].items.count == ids.count - 1 && !docks[0].items.contains { $0.kind == kind }
            check("\(kind) dragged away → removed, undo offered", r.away && r.removed && gone && DockNotice.shared.isVisible && DockUndo.shared.menuTitle != nil)
            if kind == .app { wait(0.3); NSApp.windows.first { $0.frame == DockNotice.shared.frame }.map { shot($0, "notice") } }
            check("  notice: \(DockNotice.shared.text)", !DockNotice.shared.text.isEmpty)
            wait(0.25)
            DockNotice.shared.debugClick()
            wait(0.1)
            check("  “Geri al” clicked → same items, same order", docks[0].items == left.items, "\(docks[0].items.map(\.kind))")
        }
        check("nothing left to undo", DockUndo.shared.menuTitle == nil)
        holdsAreFree("removals")

        // Pasteboard: other apps must not see a file, unless it lives in ~/Sidepier.
        check("app: no file URL on the pasteboard", DockDragOut.prepare(item: left.items[0], image: NSImage()).pasteboardItem.types == [.rihtimDockItem])
        check("  and no operation outside", DockDragOut.current!.operationMask(.outsideApplication).isEmpty)
        check("~/Sidepier file: file URL, move only", DockDragOut.prepare(item: left.items[4], image: NSImage()).pasteboardItem.types.contains(.fileURL)
            && DockDragOut.current!.operationMask(.outsideApplication) == .move)

        // A link elsewhere that points into ~/Sidepier (or to the Desktop) is not "ours": it must stay where it is.
        let link = ConfigStore.shared.directory.appendingPathComponent("link.txt")
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: store)
        check("link to a ~/Sidepier file stays put", !DesktopTidy.isStored(link) && DesktopTidy.putBack(link) == nil && FileOps.exists(link))
        try? FileManager.default.removeItem(at: link)

        // Renamed in the Finder, then taken off the dock: undo still finds it.
        let renamed = DesktopTidy.storeURL.appendingPathComponent("yeni ad.txt")
        try? FileManager.default.moveItem(at: store, to: renamed)
        ConfigStore.shared.updateDock(left.id) { $0.items.remove(at: 4) }
        DockUndo.shared.recordRemoval(item: left.items[4], dockID: left.id, index: 4)
        wait(0.6)
        check("undo offered for a renamed ~/Sidepier file", DockUndo.shared.menuTitle != nil)
        DockUndo.shared.undo()
        check("  and it works", docks[0].items.map(\.id) == ids)
        try? FileManager.default.moveItem(at: renamed, to: store)
        wait(0.6)

        // On the shelf, then moved off the Desktop by Sidepier: the shelf follows.
        let shelved = DesktopImport.desktopURL.appendingPathComponent("raf.txt")
        try? Data("r".utf8).write(to: shelved)
        ConfigStore.shared.update { $0.shelfPaths = [shelved.standardizedFileURL.path] }
        let moved = DesktopTidy.adopt([shelved])[0]
        check("shelf follows a file into ~/Sidepier", ConfigStore.shared.settings.shelfPaths == [moved.standardizedFileURL.path] && FileOps.exists(moved))
        let back = DesktopTidy.putBack(moved)
        check("  and back", back != nil && ConfigStore.shared.settings.shelfPaths == [back!.standardizedFileURL.path])
        ConfigStore.shared.update { $0.shelfPaths = [] }
        check("adding to a dock that is gone moves nothing", UIActions.add([back!], to: UUID()) == 0 && FileOps.exists(back!))

        // File moved away by Finder → item goes, no undo.
        let desk = DesktopImport.desktopURL.appendingPathComponent("dosya.txt")
        c.view.startDrag(cellIndex: index(.file))
        DockDragOut.prepare(item: left.items[4], image: NSImage())
        try? FileManager.default.moveItem(at: store, to: desk)
        _ = c.view.dragEnded(at: away, operation: .move, cancelled: false)
        wait(0.6)
        check("file moved to the Desktop → item gone, no undo", !docks[0].items.contains { $0.kind == .file } && DockUndo.shared.menuTitle == nil
            && FileManager.default.fileExists(atPath: desk.path))

        // Recorded by settings, but the file went back to the Desktop: not offered.
        DockUndo.shared.recordRemoval(item: left.items[4], dockID: left.id, index: 4)
        check("put back on the Desktop → undo not offered", DockUndo.shared.menuTitle == nil)

        // Look
        ConfigStore.shared.updateDock(left.id) { $0.style = DockStyle(background: .clear, tint: "#336699", opacity: 0.5, cornerRadius: 90) }
        wait(0.3)
        check("style reaches the background", c.view.debugBackground.radius == Theme.maxCornerRadius && c.view.debugBackground.style?.background == .clear)
        check("clear background → label shadow, only here", c.view.cells[1].labelShadow != nil && dock(1).view.cells[1].labelShadow == nil)
        shot(c.panel, "style")
        ConfigStore.shared.updateDock(left.id) { $0.style = DockStyle() }
        check("style reset", c.view.debugBackground.radius == Theme.dockCornerRadius && c.view.cells[1].labelShadow == nil)
    }

    private static func info(_ c: DockController, id: UUID, at screen: NSPoint) -> FakeDrag {
        let f = FakeDrag()
        f.pb.clearContents()
        f.pb.setString(id.uuidString, forType: .rihtimDockItem)
        f.point = c.panel.convertPoint(fromScreen: screen)
        return f
    }

    /// The shelf window stays until the user closes it, and doesn't keep the dock out.
    private static func shelf() {
        let shelf = ShelfController.shared, c = dock(0)
        let files = (0..<4).map { DesktopImport.desktopURL.appendingPathComponent("raf\($0).txt") }
        files.forEach { try? Data("r".utf8).write(to: $0) }
        c.reveal(animated: false)
        let screen = c.panel.screen ?? NSScreen.screens[0]
        shelf.show(anchor: c.panel.frame, edge: c.def.edge, screen: screen)
        shelf.add(Array(files.prefix(2)))
        wait(0.4)
        guard let w = NSApp.windows.first(where: { $0.windowNumber == shelf.panelWindowNumber }) else { return check("shelf window", false) }
        shot(w, "raf")
        check("shelf open, dock may hide", shelf.isOpen && !DockManager.shared.isHeldGlobally)
        FolderPreviewController.shared.show(item: DockItem(kind: .folder, url: DesktopImport.desktopURL), anchor: c.panel.frame, edge: c.def.edge, screen: screen)
        wait(0.6)
        check("shelf stays when a folder opens", shelf.isOpen)
        FolderPreviewController.shared.close()
        NSApp.deactivate()
        wait(0.6)
        check("shelf stays when the app is not active", shelf.isOpen && w.isVisible)
        func find<T: NSView>(_ v: NSView, _ ok: (T) -> Bool) -> T? {
            if let t = v as? T, ok(t) { return t }
            for s in v.subviews { if let f: T = find(s, ok) { return f } }
            return nil
        }
        w.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY))
        shelf.markMovedForTest()
        let before = w.frame
        shelf.add(files)
        wait(0.2)
        check("moved shelf stays where it is", abs(w.frame.minX - before.minX) < 1 && abs(w.frame.maxY - before.maxY) < 1, "\(before) \(w.frame)")
        let x: NSButton? = find(w.contentView!) { $0.accessibilityLabel() == L("Rafı kapat", "Close Shelf") }
        x?.performClick(nil)
        wait(0.4)
        check("✕ closes the shelf", x != nil && !shelf.isOpen && !w.isVisible)
        shelf.show(anchor: c.panel.frame, edge: c.def.edge, screen: screen)
        wait(0.3)
        check("opens next to the dock again", w.frame.minX != before.minX)
        w.cancelOperation(nil)
        wait(0.3)
        check("Esc closes the shelf", !shelf.isOpen)
        shelf.clearAll()
        files.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    private static func drops() {
        let group = docks[0].items.first { $0.kind == .group }!, kids = group.children!
        let a = dock(0), b = dock(1)
        a.reveal(animated: false)
        a.activate(a.view.cells.first { $0.itemID == group.id }!)
        wait(0.2)
        let panel = GroupPanelController.shared
        check("group panel open", panel.isOpen)
        check("let go inside the group panel is not away", !DockDragRules.isAway(NSPoint(x: panel.openFrame!.midX, y: panel.openFrame!.midY), from: m.keepZones()))

        // Group child → the other dock, through the real drop methods.
        b.reveal(animated: false)
        let bg = b.geometry!.bgFrame
        DockDragOut.prepare(item: kids[0], image: NSImage())
        let i1 = info(b, id: kids[0].id, at: NSPoint(x: bg.midX, y: bg.minY + 8))
        check("dock accepts the group's item", b.view.draggingEntered(i1) == .move && b.isHeld)
        check("dropped", b.view.performDragOperation(i1))
        b.view.draggingEnded(i1)
        wait(0.1)
        check("item moved out of the group into the dock", docks[1].items.last?.id == kids[0].id && docks[0].items.first { $0.id == group.id }?.children?.count == 2)
        check("open group panel follows", panel.isOpen && panel.debugState.contains("children=2"), panel.debugState)

        // Group child let go far away.
        let sf = NSScreen.screens[0].frame
        let far = NSPoint(x: sf.midX, y: sf.minY + 40)
        let removed = DockDragOut.prepare(item: kids[1], image: NSImage(size: NSSize(width: 40, height: 40))).ended(at: far, operation: [], cancelled: false)
        check("group item let go away → removed", removed && docks[0].items.first { $0.id == group.id }?.children?.map(\.id) == [kids[2].id])
        DockUndo.shared.undo()
        check("undo → back in the group", docks[0].items.first { $0.id == group.id }?.children?.map(\.id) == [kids[1].id, kids[2].id])
        m.removeItem(group.id)
        check("group removed → its panel closes", !panel.isOpen)
        DockUndo.shared.undo()

        // Cancelled over a dock: draggingEnded without draggingExited must not leave a gap or a hold.
        let i2 = info(b, id: kids[1].id, at: NSPoint(x: bg.midX, y: bg.midY))
        _ = b.view.draggingEntered(i2)
        b.view.draggingEnded(i2)
        holdsAreFree("a drag that ended without leaving")

        // A dock that is a little too long shrinks its icons (so they can still grow under the pointer).
        func fitted(_ n: Int, magnify: Bool = true) -> CGFloat {
            DockLayoutEngine.fitted(DockMetrics(edge: .right, icon: 52, labels: true, magnify: magnify),
                                    kinds: [.search] + Array(repeating: .item(.app), count: n), available: 780).icon
        }
        check("10 items shrink to fit", fitted(10) < 52 && fitted(10) >= 0.6 * 52, "\(fitted(10))")
        check("7 items keep their size", fitted(7) == 52)
        check("30 items scroll at full size", fitted(30) == 52)
        check("no magnification, no shrinking", fitted(10, magnify: false) == 52)

        // Overflow: a drag resting near the end scrolls.
        let many = (0..<40).map { _ in DockItem(widget: WidgetSpec(type: .link)) }
        let old = docks[1].items
        ConfigStore.shared.updateDock(docks[1].id) { $0.items = old + many }
        wait(0.1)
        let g = b.geometry!
        check("overflowing", g.overflow)
        let end = info(b, id: old[0].id, at: NSPoint(x: g.bgFrame.midX, y: g.bgFrame.minY + 6))
        _ = b.view.draggingEntered(end)
        for _ in 0..<15 { _ = b.view.draggingUpdated(end); wait(0.02) }
        let down = b.view.debugScroll
        check("drag near the end scrolls", down > 50, "\(down)")
        shot(b.panel, "overflow")
        check("glass covers the whole dock", b.view.debugGlassFits)
        end.point = b.panel.convertPoint(fromScreen: NSPoint(x: g.bgFrame.midX, y: g.bgFrame.maxY - 6))
        for _ in 0..<60 { _ = b.view.draggingUpdated(end); wait(0.02) }
        check("and back to the start", b.view.debugScroll < 1, "\(b.view.debugScroll)")
        b.view.draggingExited(end)
        ConfigStore.shared.updateDock(docks[1].id) { $0.items = old }
        holdsAreFree("overflow")

        // Fifteen rebuilds with the button down and a drag running.
        a.view.startDrag(cellIndex: 1)
        for n in 0..<15 {
            ConfigStore.shared.updateDock(docks[0].id) { if n % 2 == 0 { $0.items.insert(DockItem(kind: .separator), at: 0) } else { $0.items.removeFirst() } }
            m.screensChanged()
        }
        ConfigStore.shared.updateDock(docks[0].id) { $0.items.removeAll { $0.kind == .separator } }
        _ = a.view.dragEnded(at: far, operation: [], cancelled: true)
        holdsAreFree("rebuilds during a drag")

        a.hide(animated: false)
        check("auto-hide still hides", a.visibility == .hidden)
    }

    private static func profiles() {
        let ids = docks.map(\.id)
        ConfigStore.shared.update { $0.addProfile(named: "İkinci", copyingCurrent: true, currentName: "Birinci") }
        ConfigStore.shared.update { $0.switchToNextProfile() }
        check("profile name shown", DockNotice.shared.isVisible && DockNotice.shared.text == "Birinci")
        check("old docks are back", docks.map(\.id) == ids && Set(m.controllers.keys) == Set(ids))
        let c = dock(0)
        let calc = docks[0].items.first { $0.kind == .app }!
        m.removeItem(calc.id)
        c.reveal(animated: false)
        c.activate(c.view.cells.first { $0.kind == .item(.group) }!)
        let i = c.view.cells.firstIndex { $0.kind == .item(.widget) }!
        c.view.startDrag(cellIndex: i)
        DockDragOut.prepare(item: c.view.cells[i].item!, image: NSImage(size: NSSize(width: 10, height: 10)))
        ConfigStore.shared.update { $0.switchToNextProfile() }   // open dock, open group panel, running drag
        let sf = NSScreen.screens[0].frame
        let count = docks[0].items.count
        check("switch during a drag: nothing is removed", !c.view.dragEnded(at: NSPoint(x: sf.midX, y: sf.midY), operation: [], cancelled: false) && docks[0].items.count == count)
        wait(0.4)
        check("old dock is gone, panel closed", !c.panel.isVisible && !GroupPanelController.shared.isOpen && Set(m.controllers.keys) == Set(docks.map(\.id)))
        check("undo of the other profile's item not offered", DockUndo.shared.menuTitle == nil)
        c.reconcile(); c.reveal()
        check("a torn-down dock can't come back", !c.panel.isVisible)
        holdsAreFree("a profile switch")
        ConfigStore.shared.update { $0.switchToNextProfile() }
        check("offered again in its own profile", DockUndo.shared.menuTitle != nil)
        DockUndo.shared.undo()

        // The same ~/Sidepier file in two profiles, put back on the Desktop from one of them.
        let f = DesktopTidy.storeURL.appendingPathComponent("ortak.txt")
        try? Data("y".utf8).write(to: f)
        let mine = DockItem(kind: .file, url: f)
        var theirs = mine
        theirs.id = UUID()
        ConfigStore.shared.updateDock(docks[0].id) { $0.items.append(mine) }
        ConfigStore.shared.update { s in
            let k = s.profiles.firstIndex { $0.id != s.activeProfileID }!
            s.profiles[k].docks[0].items.append(theirs)
        }
        DesktopTidy.remove(mine, fromDock: docks[0].id)
        ConfigStore.shared.update { $0.switchToNextProfile() }
        let other = docks[0].items.first { $0.id == theirs.id }
        check("other profile's item follows the file to the Desktop", other?.exists == true && other?.url?.lastPathComponent == "ortak.txt"
            && DesktopTidy.isOnDesktop(other!.url!), other?.url?.path ?? "nil")
        ConfigStore.shared.update { $0.switchToNextProfile() }
    }

    private static func keyboard() {
        func press(_ c: DockController, _ code: UInt16, _ ch: String = "") {
            c.panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: c.panel.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!)
        }
        let front = NSWorkspace.shared.frontmostApplication
        let a = dock(0), b = dock(1), items = docks[0].items
        for c in [a, b] { c.hide(animated: false) }
        a.reveal(animated: false)
        check("opened without the hot key: no focus", !a.panel.isKeyWindow && a.view.debugKeyRing == nil && !a.panel.canBecomeKey)
        a.hide(animated: false)
        m.toggleAll(keyboard: true)
        wait(0.1)
        check("hot key: dock has the keys, app in front unchanged", a.panel.isKeyWindow && NSWorkspace.shared.frontmostApplication == front)
        check("ring on the first item", a.view.keyIndex == 1 && a.view.debugKeyRing != nil)
        wait(0.3)
        shot(a.panel, "ring")
        press(a, 125)
        check("arrow moves", a.view.keyIndex.map { a.view.cells[$0].isDivider } == false && a.view.keyIndex != 1)
        press(a, 34, "a")
        check("letter jumps to Araçlar", a.view.keyIndex.map { a.view.cells[$0].displayName }?.hasPrefix("A") == true)
        press(a, 48)
        check("Tab → other dock", b.panel.isKeyWindow && b.view.keyIndex != nil && a.view.keyIndex == nil && a.isShown)
        press(b, 48)
        check("Tab → back", a.panel.isKeyWindow && a.view.keyIndex == 1)
        press(a, 51)
        check("Delete removes, focus stays in the dock", docks[0].items.count == items.count - 1 && a.view.keyIndex != nil && a.panel.isKeyWindow)
        DockUndo.shared.undo()
        check("undo", docks[0].items == items)
        press(a, 53)
        wait(0.6)
        check("Esc closes and gives the keys back", !a.panel.isKeyWindow && !b.panel.isKeyWindow && a.visibility == .hidden && b.visibility == .hidden
            && NSApp.keyWindow == nil && NSWorkspace.shared.frontmostApplication == front, m.debugReport())
        holdsAreFree("keyboard use")
    }
}

/// Drop info without a drag, to call a dock's drop methods directly.
private final class FakeDrag: NSObject, NSDraggingInfo {
    let pb = NSPasteboard(name: NSPasteboard.Name("com.rihtim.docktest"))
    var point = NSPoint.zero
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggingLocation: NSPoint { point }
    var draggedImageLocation: NSPoint { point }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pb }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
#endif
