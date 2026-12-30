import AppKit

/// "Masaüstünü temiz tut": anything added to a dock straight from the Desktop is moved into
/// ~/Sidepier so it leaves the Desktop. "Masaüstüne geri koy" moves it back. Nothing is ever deleted.
enum DesktopTidy {
    static var storeURL: URL {
        if let t = testDir("RIHTIM_TEST_STORE") { return t }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(storeName, isDirectory: true)
    }

    /// The app used to be called Rıhtım: whoever already has that folder keeps it.
    static let storeName: String = {
        let old = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Rıhtım", isDirectory: true)
        return FileManager.default.fileExists(atPath: old.path) ? "Rıhtım" : "Sidepier"
    }()

    /// Test override, honoured only in isolated runs (RIHTIM_CONFIG_DIR set).
    static func testDir(_ key: String) -> URL? {
        guard testEnv("RIHTIM_CONFIG_DIR") != nil, let p = testEnv(key), !p.isEmpty else { return nil }
        return URL(fileURLWithPath: p, isDirectory: true)
    }

    private static func parent(_ u: URL) -> String {
        u.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().path
    }

    private static func norm(_ u: URL) -> String {
        u.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// The folder of the item itself counts too: a link elsewhere that points here must not be moved.
    private static func isIn(_ folder: URL, _ u: URL) -> Bool {
        let f = norm(folder)
        return parent(u) == f && norm(u.deletingLastPathComponent()) == f
    }

    static func isOnDesktop(_ u: URL) -> Bool { isIn(DesktopImport.desktopURL, u) }

    /// True when the item lives in ~/Sidepier (it came from the Desktop).
    static func isStored(_ u: URL?) -> Bool {
        guard let u else { return false }
        return isIn(storeURL, u)
    }

    /// Same for a path whose file may be gone already.
    static func isStorePath(_ path: String) -> Bool {
        norm(URL(fileURLWithPath: path).deletingLastPathComponent()) == norm(storeURL)
    }

    /// Moves Desktop items into ~/Sidepier (when the setting is on) and returns the URLs the dock
    /// should keep. Items from elsewhere, and any move that fails, keep their original URL.
    static func adopt(_ urls: [URL]) -> [URL] {
        guard ConfigStore.shared.settings.moveDesktopDrops else { return urls }
        let fm = FileManager.default
        return urls.map { u in
            guard isOnDesktop(u), fm.fileExists(atPath: u.path) else { return u }
            do {
                try fm.createDirectory(at: storeURL, withIntermediateDirectories: true)
                let dest = FileOps.uniqueDestination(for: u, in: storeURL)
                let from = u.standardizedFileURL.path   // before the move: the result depends on the file being there
                try fm.moveItem(at: u, to: dest)
                moved(from, to: dest)
                return dest
            } catch {
                NSLog("Sidepier: could not move \(u.path) off the Desktop: \(error)")
                return u
            }
        }
    }

    /// The shelf keeps paths only, so it has to hear about our own moves.
    private static func moved(_ from: String, to new: URL) {
        ItemResolver.expire()
        guard ConfigStore.shared.settings.shelfPaths.contains(from) else { return }
        ConfigStore.shared.update { s in s.shelfPaths = s.shelfPaths.map { $0 == from ? new.standardizedFileURL.path : $0 } }
    }

    /// Moves a stored item back to the Desktop. Returns the new URL, or nil on failure.
    @discardableResult
    static func putBack(_ u: URL) -> URL? {
        guard isStored(u), FileManager.default.fileExists(atPath: u.path) else { return nil }
        let dest = FileOps.uniqueDestination(for: u, in: DesktopImport.desktopURL)
        let from = u.standardizedFileURL.path
        do {
            try FileManager.default.moveItem(at: u, to: dest)
            moved(from, to: dest)
            return dest
        } catch {
            NSLog("Sidepier: could not move \(u.path) back to the Desktop: \(error)")
            return nil
        }
    }

    /// Removes an item from a dock; if it came from the Desktop it goes back there first,
    /// so nothing is left behind in ~/Sidepier (then there is no "Geri al": the file has moved).
    static func remove(_ item: DockItem, fromDock dockID: UUID) {
        var undoable = true
        if isStored(item.url), let u = item.url {
            if putBack(u) == nil {
                let a = NSAlert()
                a.messageText = L("Masaüstüne geri konamadı", "Couldn't put it back on the Desktop")
                a.informativeText = L("Öğe dock'ta kaldı. Dosya şurada: ", "The item stays in the dock. The file is here: ") + u.path
                NSApp.activate()   // otherwise it can wait unseen behind other windows
                a.runModal()
                return
            }
            undoable = false
        }
        DockManager.shared.removeItem(item.id, undoable: undoable)
    }

    static func openStoreInFinder() {
        try? FileManager.default.createDirectory(at: storeURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(storeURL)
    }
}

/// Quick layout choice: left dock, right dock, or both.
enum EdgePreset: String, CaseIterable {
    case left, right, both

    var title: String {
        switch self {
        case .left: return L("Sol", "Left")
        case .right: return L("Sağ", "Right")
        case .both: return L("Sol ve sağ", "Left and right")
        }
    }

    /// Enables the left/right docks for the preset. A missing side gets a new empty dock;
    /// switching sides only (left ↔ right) moves the existing dock so its items come along.
    func apply() {
        ConfigStore.shared.update { s in
            let li = s.docks.firstIndex { $0.edge == .left }
            let ri = s.docks.firstIndex { $0.edge == .right }
            switch self {
            case .left, .right:
                let want: DockEdge = self == .left ? .left : .right
                let wantIdx = want == .left ? li : ri
                let otherIdx = want == .left ? ri : li
                if let w = wantIdx {
                    s.docks[w].enabled = true
                    if let o = otherIdx { s.docks[o].enabled = false }
                } else if let o = otherIdx {
                    s.docks[o].edge = want
                    s.docks[o].enabled = true
                } else {
                    s.docks.append(DockDef(name: want == .left ? L("Sol", "Left") : L("Sağ", "Right"), edge: want))
                }
            case .both:
                if let l = li { s.docks[l].enabled = true } else { s.docks.append(DockDef(name: L("Sol", "Left"), edge: .left)) }
                if let r = ri { s.docks[r].enabled = true } else { s.docks.append(DockDef(name: L("Sağ", "Right"), edge: .right)) }
            }
        }
    }
}

/// Which edges have an enabled dock. Toggling an edge on creates an empty dock there if none exists.
enum EdgeLayout {
    static var enabledEdges: Set<DockEdge> {
        Set(ConfigStore.shared.settings.docks.filter { $0.enabled }.map(\.edge))
    }

    static func title(_ e: DockEdge) -> String {
        switch e {
        case .left: return L("Sol", "Left")
        case .right: return L("Sağ", "Right")
        case .top: return L("Üst", "Top")
        case .bottom: return L("Alt", "Bottom")
        }
    }

    /// Turns the dock(s) on `edge` on or off. Turning off the last enabled edge is refused (returns false).
    @discardableResult
    static func set(_ edge: DockEdge, on: Bool) -> Bool {
        if !on, enabledEdges == [edge] { return false }
        let name = title(edge)   // computed outside update (L() reads settings)
        ConfigStore.shared.update { s in
            let idx = s.docks.indices.filter { s.docks[$0].edge == edge }
            if on {
                if let first = idx.first { s.docks[first].enabled = true }
                else { s.docks.append(DockDef(name: name, edge: edge)) }
            } else {
                for i in idx { s.docks[i].enabled = false }
            }
        }
        return true
    }

    static func toggle(_ edge: DockEdge) { set(edge, on: !enabledEdges.contains(edge)) }
}
