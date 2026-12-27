#if DEV
import AppKit

/// OWNER: Folder agent (C). Test hooks, active ONLY for isolated runs (RIHTIM_CONFIG_DIR set).
///
/// Post `com.rihtim.debug.C.<pid>` (DistributedNotificationCenter; the pid keeps parallel test
/// instances apart) with userInfo
/// `["cmd": …, "arg": …, "arg2": …]`. Commands:
///   preview PATH · nav PATH · back · mode grid|list · filter Q · sort name|modified|added|kind|size
///   select 0,2,5 · ql · close · shelf-add PATHS(\n) · shelf-show · shelf-close · search Q · search-close
///   import · dump · selftest DIR [OTHER_VOLUME_DIR]
/// `dump` writes state to $RIHTIM_CONFIG_DIR/debug-C.json. `RIHTIM_SELFTEST_C=1` runs the self test
/// once at start in a temporary folder.
enum FolderDebugHooks {
    private static var installed = false
    static let name = Notification.Name("com.rihtim.debug.C.\(getpid())")

    static var enabled: Bool {
        !(ProcessInfo.processInfo.environment["RIHTIM_CONFIG_DIR"] ?? "").isEmpty
    }

    static func installIfNeeded() {
        guard enabled, !installed else { return }
        installed = true
        DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { n in
            let info = n.userInfo as? [String: String] ?? [:]
            handle(info["cmd"] ?? "", info["arg"] ?? "", info["arg2"])
        }
        if ProcessInfo.processInfo.environment["RIHTIM_SELFTEST_C"] == "1" {
            DispatchQueue.global().async {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rihtim-selftest-\(getpid())")
                runSelfTest(in: dir, otherVolume: ProcessInfo.processInfo.environment["RIHTIM_SELFTEST_OTHERVOL"].map { URL(fileURLWithPath: $0) })
            }
        }
    }

    private static func leftAnchor() -> (NSRect, NSScreen) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let f = screen.visibleFrame
        return (NSRect(x: f.minX + 8, y: f.midY - 30, width: 60, height: 60), screen)
    }

    private static func handle(_ cmd: String, _ arg: String, _ arg2: String?) {
        let fp = FolderPreviewController.shared
        switch cmd {
        case "preview":
            let (a, s) = leftAnchor()
            fp.show(item: DockItem(kind: .folder, url: URL(fileURLWithPath: arg)), anchor: a, edge: .left, screen: s)
        case "nav": fp.navigate(into: URL(fileURLWithPath: arg))
        case "back": fp.goBack()
        case "mode": fp.setMode(arg == "list" ? .list : .grid)
        case "filter": fp.setFilter(arg)
        case "sort": if let k = SortKey(rawValue: arg) { fp.setSort(k) }
        case "select": fp.selectForTest(arg.split(separator: ",").compactMap { Int($0) })
        case "ql": fp.quickLookForTest()
        case "close": fp.close()
        case "shelf-add": ShelfController.shared.add(arg.split(separator: "\n").map { URL(fileURLWithPath: String($0)) })
        case "shelf-show":
            let (a, s) = leftAnchor()
            ShelfController.shared.show(anchor: a.offsetBy(dx: 0, dy: -120), edge: .left, screen: s)
        case "shelf-close": ShelfController.shared.close()
        case "search":
            SearchController.shared.show()
            if !arg.isEmpty { SearchController.shared.setQuery(arg) }
        case "search-close": SearchController.shared.close()
        case "import":
            if let d = ConfigStore.shared.settings.docks.first { NSLog("Rıhtım debug: imported \(DesktopImport.importDesktopFolders(into: d.id))") }
        case "dump": dump()
        case "selftest":
            let other = arg2.map { URL(fileURLWithPath: $0) }
            DispatchQueue.global().async { runSelfTest(in: URL(fileURLWithPath: arg), otherVolume: other) }
        default: NSLog("Rıhtım debug: unknown command \(cmd)")
        }
    }

    private static func dump() {
        let fp = FolderPreviewController.shared
        let state: [String: Any] = [
            "previewOpen": fp.isOpen,
            "previewWindow": fp.panelWindowNumber,
            "previewFolder": fp.currentURL?.path ?? "",
            "previewNames": fp.visibleEntryNames,
            "shelfOpen": ShelfController.shared.isOpen,
            "shelfWindow": ShelfController.shared.panelWindowNumber,
            "shelfPaths": ConfigStore.shared.settings.shelfPaths,
            "searchOpen": SearchController.shared.isOpen,
            "searchKey": SearchController.shared.isKey,
            "searchWindow": SearchController.shared.panelWindowNumber,
            "searchResults": SearchController.shared.resultPaths,
            "searchScopes": SearchController.scopes().map(\.path),
        ]
        let url = ConfigStore.shared.directory.appendingPathComponent("debug-C.json")
        if let d = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: url)
        }
    }

    // MARK: - Self test (scratch folders only)

    /// Polls from the background test thread while the main queue keeps running.
    private static func spin(_ seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !onMain(done) && Date() < end { Thread.sleep(forTimeInterval: 0.02) }
    }

    @discardableResult
    private static func onMain<T>(_ work: () -> T) -> T {
        Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
    }

    /// Runs on a background thread (main-thread APIs are wrapped in `onMain`).
    static func runSelfTest(in dir: URL, otherVolume: URL?) {
        var lines: [String] = []
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            lines.append((ok ? "PASS " : "FAIL ") + what)
            if !ok { failures += 1 }
        }
        let fm = FileManager.default
        func write(_ u: URL, _ s: String) { try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? s.write(to: u, atomically: true, encoding: .utf8) }
        func read(_ u: URL) -> String? { try? String(contentsOf: u, encoding: .utf8) }
        func ex(_ u: URL) -> Bool { fm.fileExists(atPath: u.path) }

        let root = dir.appendingPathComponent("fileops-\(Int(Date().timeIntervalSince1970))")
        let src = root.appendingPathComponent("src"), dst = root.appendingPathComponent("dst")
        try? fm.createDirectory(at: src, withIntermediateDirectories: true)
        try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
        write(src.appendingPathComponent("a.txt"), "A-src")
        write(src.appendingPathComponent("b.txt"), "B-src")
        write(src.appendingPathComponent("sub/c.txt"), "C")
        write(src.appendingPathComponent("Tool.app/Contents/Info.plist"), "<plist/>")
        write(dst.appendingPathComponent("a.txt"), "A-dst")
        write(dst.appendingPathComponent("b 2.txt"), "B2-dst")
        write(dst.appendingPathComponent("sub/x.txt"), "X")
        write(dst.appendingPathComponent("Tool.app/Contents/Info.plist"), "<plist/>")
        lines.append("root: \(root.path)")

        // 1. Same-volume move with a name collision → "a 2.txt", source gone, existing untouched.
        check(FileOps.sameVolume(src, dst), "src and dst on same volume")
        check(FileOps.drop([src.appendingPathComponent("a.txt")], onto: dst, copy: false), "drop(move) returns true")
        check(!ex(src.appendingPathComponent("a.txt")), "moved: source a.txt gone")
        check(read(dst.appendingPathComponent("a 2.txt")) == "A-src", "moved: collision became 'a 2.txt' with source content")
        check(read(dst.appendingPathComponent("a.txt")) == "A-dst", "existing a.txt not overwritten")

        // 2. Forced copy (⌥) keeps the source; "b.txt" is free; next copy skips existing "b 2.txt" → "b 3.txt".
        var r = FileOps.transfer([src.appendingPathComponent("b.txt")], into: dst, forceCopy: true)
        check(r.count == 1 && r[0].ok && r[0].operation == .copy && r[0].destination?.lastPathComponent == "b.txt", "copy: b.txt → dst/b.txt")
        check(ex(src.appendingPathComponent("b.txt")), "copy: source b.txt still there")
        r = FileOps.transfer([src.appendingPathComponent("b.txt")], into: dst, forceCopy: true)
        check(r.first?.destination?.lastPathComponent == "b 3.txt", "copy again: 'b 2.txt' taken → 'b 3.txt' (got \(r.first?.destination?.lastPathComponent ?? "nil"))")
        check(read(dst.appendingPathComponent("b 2.txt")) == "B2-dst", "existing 'b 2.txt' untouched")

        // 3. Folder and package collisions.
        r = FileOps.transfer([src.appendingPathComponent("sub")], into: dst, forceCopy: false)
        check(r.first?.destination?.lastPathComponent == "sub 2" && read(dst.appendingPathComponent("sub 2/c.txt")) == "C", "folder collision → 'sub 2' (moved with contents)")
        r = FileOps.transfer([src.appendingPathComponent("Tool.app")], into: dst, forceCopy: true)
        check(r.first?.destination?.lastPathComponent == "Tool 2.app", "package collision → 'Tool 2.app'")

        // 4. Refusals.
        let inner = dst.appendingPathComponent("sub 2")
        check(FileOps.transfer([dst.appendingPathComponent("sub 2")], into: inner, forceCopy: false).isEmpty, "folder into itself refused")
        check(FileOps.transfer([dst], into: inner, forceCopy: true).isEmpty, "folder into its own subfolder refused")
        check(FileOps.transfer([dst.appendingPathComponent("a.txt")], into: dst, forceCopy: false).isEmpty, "move onto own parent is a no-op")
        check(!FileOps.drop([root.appendingPathComponent("nope.txt")], onto: dst, copy: false), "missing source → false")
        check(!FileOps.drop([dst.appendingPathComponent("a.txt")], onto: dst.appendingPathComponent("a.txt"), copy: false), "drop onto a file → false")
        check(FileOps.proposedOperation([src.appendingPathComponent("b.txt")], onto: dst, copy: false) == .move, "proposed op same volume = move")
        check(FileOps.proposedOperation([src.appendingPathComponent("b.txt")], onto: dst, copy: true) == .copy, "proposed op with ⌥ = copy")

        // 5. Cross-volume: a plain drop copies (source stays).
        if let other = otherVolume {
            try? fm.createDirectory(at: other, withIntermediateDirectories: true)
            check(!FileOps.sameVolume(src, other), "other volume detected as different")
            check(FileOps.proposedOperation([src.appendingPathComponent("b.txt")], onto: other, copy: false) == .copy, "proposed op other volume = copy")
            check(FileOps.drop([src.appendingPathComponent("b.txt")], onto: other, copy: false), "drop onto other volume returns true")
            spin(3) { ex(other.appendingPathComponent("b.txt")) }
            check(read(other.appendingPathComponent("b.txt")) == "B-src" && ex(src.appendingPathComponent("b.txt")), "other volume: copied, source kept")
        } else {
            lines.append("SKIP cross-volume (no RIHTIM_SELFTEST_OTHERVOL / arg2)")
        }

        // 6. Trash (reversible).
        let t = root.appendingPathComponent("trash-me.txt")
        write(t, "bye")
        var trashed: Bool?
        onMain { FileOps.trash([t]) { trashed = $0 } }
        spin(5) { trashed != nil }
        check(trashed == true && !ex(t), "trash: moved to Trash (recycle), gone from folder")

        // 7. Live refresh watcher.
        var fired = false
        let w = onMain { DirectoryWatcher(url: dst) { fired = true } }
        write(dst.appendingPathComponent("new.txt"), "n")
        spin(2) { fired }
        onMain { w?.stop() }
        check(fired, "DirectoryWatcher fires on a new file")

        // 8. Listing / sorting / filter.
        let listed = FileListing.load(dst) ?? []
        let names = FileListing.sorted(listed, by: SortOrder(key: .name, ascending: true)).map(\.url.lastPathComponent)
        lines.append("dst sorted by name: \(names)")
        check(names.first == "a 2.txt" || names.first == "a.txt", "name sort starts with a…")
        let bySize = FileListing.sorted(listed, by: SortOrder(key: .size, ascending: false))
        check(bySize.last?.size == nil && bySize.first?.size != nil, "size sort: biggest first, folders/packages (no size) last")
        check(FileListing.filter(listed, query: "B 3").count == 1, "filter 'B 3' finds 'b 3.txt' (case-insensitive)")
        check(FileOps.uniqueDestination(for: URL(fileURLWithPath: "/x/.zshrc"), in: dst).lastPathComponent == ".zshrc", "dot-file name kept")

        // 8b. Dock items follow a rename, notice a deletion, and never wait for a dead server.
        let old = root.appendingPathComponent("item.txt"), new = root.appendingPathComponent("renamed.txt")
        write(old, "i")
        let item = DockItem(kind: .file, url: old)
        check(item.exists && item.displayName.hasPrefix("item"), "dock item found")
        try? fm.moveItem(at: old, to: new)
        Thread.sleep(forTimeInterval: 0.6)
        check(item.exists && item.url?.lastPathComponent == "renamed.txt" && item.displayName.hasPrefix("renamed"), "dock item follows a rename")
        try? fm.removeItem(at: new)
        Thread.sleep(forTimeInterval: 0.6)
        check(!item.exists, "dock item notices a deletion")

        let server = root.appendingPathComponent("server"), share = server.appendingPathComponent("share.txt")
        write(share, "s")
        let remote = DockItem(kind: .file, url: share)
        setenv("RIHTIM_TEST_REMOTE", server.path, 1)
        setenv("RIHTIM_TEST_REMOTE_DELAY", "1.5", 1)
        var announced = false
        let token = NotificationCenter.default.addObserver(forName: .rihtimItemResolved, object: nil, queue: .main) { n in if n.object as? String == remote.path { announced = true } }
        try? fm.removeItem(at: share)
        var started = Date()
        onMain { _ = (remote.url, remote.exists, remote.displayName, remote.icon, remote.bundleID) }
        check(Date().timeIntervalSince(started) < 0.2 && remote.exists, "slow server: answers at once")
        spin(4) { announced }
        check(announced && !remote.exists, "slow server: real state arrives later")
        NotificationCenter.default.removeObserver(token)
        unsetenv("RIHTIM_TEST_REMOTE")
        check(Volumes.isRemote("/Volumes/yok-\(getpid())/a") && !Volumes.isRemote("/Applications") && !Volumes.isRemote(NSHomeDirectory()), "unmounted volume is remote, local folders aren't")

        // 8c. Badges: parsed by bundle id; a hung tool is killed.
        let sample = "\"CFBundleIdentifier\"=\"a.b\"\n\"StatusLabel\"={ \"label\"=\"60\" }\n\"CFBundleIdentifier\"=\"c.d\"\n\"StatusLabel\"=[ NULL ] \n\"CFBundleIdentifier\"=\"e.f\"\n\"StatusLabel\"={ \"label\"=\"\" }\n"
        check(DockBadgeMonitor.parse(sample) == ["a.b": "60"], "badge output parsed")
        check(DockBadgeMonitor.readLabels(["com.apple.finder", "com.nope.x"]) != nil, "lsappinfo answers")
        let hung = root.appendingPathComponent("hung.sh")
        write(hung, "#!/bin/sh\nexec sleep 30\n")
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hung.path)
        started = Date()
        check(DockBadgeMonitor.readLabels(["x"], tool: hung.path) == nil && Date().timeIntervalSince(started) < 5, "hung badge tool is stopped")

        onMain {
            // 9. Shelf references (dedupe, remove, clear keep files).
            let savedShelf = ConfigStore.shared.settings.shelfPaths
            ConfigStore.shared.update { $0.shelfPaths = [] }
            let s1 = dst.appendingPathComponent("a.txt"), s2 = dst.appendingPathComponent("b.txt")
            ShelfController.shared.add([s1, s2])
            ShelfController.shared.add([s1])
            check(ConfigStore.shared.settings.shelfPaths.count == 2, "shelf add dedups (2 refs)")
            ShelfController.shared.remove([s1])
            check(ConfigStore.shared.settings.shelfPaths == [s2.standardizedFileURL.path], "shelf remove single ref")
            ShelfController.shared.clearAll()
            check(ConfigStore.shared.settings.shelfPaths.isEmpty && ex(s2), "Rafı temizle forgets refs, file stays")
            check(FileEntry.make(root.appendingPathComponent("gone.txt")).missing, "missing shelf file detected")
            ConfigStore.shared.update { $0.shelfPaths = savedShelf }

            // 10. Desktop import dedupe (on a throw-away dock, settings restored afterwards).
            let savedDocks = ConfigStore.shared.settings.docks
            let desktop = DesktopImport.desktopFolderItems()
            var dock = DockDef(name: "selftest", items: Array(desktop.prefix(1)) + [DockItem(kind: .separator), DockItem(kind: .shelf)])
            dock.enabled = false
            ConfigStore.shared.update { $0.docks.append(dock) }
            let added = DesktopImport.importDesktopFolders(into: dock.id)
            check(added == max(0, desktop.count - 1), "import adds missing Desktop folders (\(added) of \(desktop.count))")
            check(DesktopImport.importDesktopFolders(into: dock.id) == 0, "second import adds nothing (dedupe)")
            let d2 = ConfigStore.shared.settings.docks.first { $0.id == dock.id }
            check(d2?.items.last?.kind == .shelf, "separator+shelf stay at the end")
            ConfigStore.shared.update { $0.docks = savedDocks }
        }

        lines.append(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        let report = lines.joined(separator: "\n")
        try? report.write(to: dir.appendingPathComponent("selftest-report.txt"), atomically: true, encoding: .utf8)
        NSLog("Rıhtım selftest C:\n\(report)")
    }
}
#endif
