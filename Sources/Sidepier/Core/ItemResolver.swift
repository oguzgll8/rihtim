import AppKit

/// Where a dock item's file is right now.
struct ItemTarget {
    var url: URL?
    var exists = false
    var name = ""
    /// Network items only: loaded together with the rest, away from the main thread.
    var icon: NSImage?
    var bundleID: String?
}

/// Answers `DockItem.url / exists / displayName / icon`. One look-up (bookmark + stat) serves them all
/// for half a second, so moved, renamed and deleted files are still noticed on the next reveal or click.
///
/// Items on a network or unmounted volume are never touched on the calling thread (a server that is gone
/// can block for minutes): they answer with the last known state, are looked up in the background and
/// post `.rihtimItemResolved` when something changed.
enum ItemResolver {
    private struct Key: Hashable { let path: String; let bookmark: Data? }
    private struct Entry { var target: ItemTarget; var time: TimeInterval }

    private static let lifetime: TimeInterval = 0.5
    private static let lock = NSLock()
    private static var entries: [Key: Entry] = [:]
    private static var loading: Set<Key> = []

    static func target(path: String, bookmark: Data?) -> ItemTarget {
        let key = Key(path: path, bookmark: bookmark)
        let known = lock.withLock { entries[key] }
        if let known, ProcessInfo.processInfo.systemUptime - known.time < lifetime { return known.target }
        guard Volumes.isRemote(known?.target.url?.path ?? path) else {
            let t = resolve(key, known: known?.target, options: [.withoutUI, .withoutMounting])
            store(t, key)
            return t
        }
        if lock.withLock({ loading.insert(key).inserted }) {
            DispatchQueue.global(qos: .userInitiated).async { loadRemote(key, known: known?.target) }
        }
        return known?.target ?? ItemTarget(url: URL(fileURLWithPath: path), exists: true, name: (path as NSString).lastPathComponent)
    }

    /// Sidepier itself moved files: look again at the next question instead of trusting the last half second.
    static func expire() {
        lock.withLock { for k in Array(entries.keys) { entries[k]?.time = 0 } }
    }

    private static func resolve(_ key: Key, known: ItemTarget?, options: URL.BookmarkResolutionOptions) -> ItemTarget {
        var stale = false
        let url = key.bookmark.flatMap { try? URL(resolvingBookmarkData: $0, options: options, relativeTo: nil, bookmarkDataIsStale: &stale) }
            ?? (key.path.isEmpty ? nil : URL(fileURLWithPath: key.path))
        guard let url else { return ItemTarget() }
        // The Finder name is the slow part: only re-read when the file moved.
        let name = known.flatMap { $0.url == url ? $0.name : nil } ?? FileManager.default.displayName(atPath: url.path)
        return ItemTarget(url: url, exists: FileManager.default.fileExists(atPath: url.path), name: name)
    }

    private static func loadRemote(_ key: Key, known: ItemTarget?) {
        #if DEV
        Volumes.simulateSlowServer()
        #endif
        var t = resolve(key, known: known, options: .withoutUI)
        let changed = known?.url != t.url || known?.exists != t.exists || known?.name != t.name
        if !changed {
            t.icon = known?.icon
            t.bundleID = known?.bundleID
        } else if t.exists, let url = t.url {
            t.icon = NSWorkspace.shared.icon(forFile: url.path)
            t.bundleID = Bundle(url: url)?.bundleIdentifier
        }
        DispatchQueue.main.async {
            store(t, key)
            lock.withLock { _ = loading.remove(key) }
            if changed { NotificationCenter.default.post(name: .rihtimItemResolved, object: key.path) }
        }
    }

    private static func store(_ t: ItemTarget, _ key: Key) {
        lock.withLock {
            if entries.count > 1000 { entries.removeAll() }   // left-overs of removed items
            entries[key] = Entry(target: t, time: ProcessInfo.processInfo.systemUptime)
        }
    }
}

enum Volumes {
    /// true for paths on a network volume, or under /Volumes with nothing mounted there.
    /// Reads the kernel's mount table only, so it never waits for a server.
    static func isRemote(_ path: String) -> Bool {
        #if DEV
        if let p = ProcessInfo.processInfo.environment["RIHTIM_TEST_REMOTE"], path.hasPrefix(p) { return true }
        #endif
        guard path.hasPrefix("/") else { return false }
        var mounts = Array(repeating: statfs(), count: Int(max(0, getfsstat(nil, 0, MNT_NOWAIT))) + 4)
        let n = getfsstat(&mounts, Int32(mounts.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        guard n > 0 else { return false }
        var best = "", local = true
        for var m in mounts.prefix(Int(n)) {
            let dir = withUnsafeBytes(of: &m.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard dir.count > best.count, dir == "/" || path == dir || path.hasPrefix(dir + "/") else { continue }
            best = dir
            local = m.f_flags & UInt32(MNT_LOCAL) != 0
        }
        return !local || (best == "/" && path.hasPrefix("/Volumes/"))
    }

    #if DEV
    /// RIHTIM_TEST_REMOTE=<path prefix> treats that folder as a network volume; RIHTIM_TEST_REMOTE_DELAY=<seconds>
    /// makes its "server" slow.
    static func simulateSlowServer() {
        if let d = ProcessInfo.processInfo.environment["RIHTIM_TEST_REMOTE_DELAY"].flatMap(Double.init) { Thread.sleep(forTimeInterval: d) }
    }
    #endif
}
