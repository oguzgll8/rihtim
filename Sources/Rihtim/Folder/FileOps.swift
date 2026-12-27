import AppKit

/// OWNER: Folder agent (C). Moving/copying dropped files, opening items, Trash.
///
/// Rules (Finder-like):
/// - same volume → move, other volume → copy; `copy: true` (⌥) always copies;
/// - nothing is ever overwritten: a taken name becomes "ad 2.ext", "ad 3.ext" …;
/// - a folder is never moved/copied into itself; moving an item onto its own parent is a no-op;
/// - Trash = `NSWorkspace.recycle` (reversible), never a permanent delete.
enum FileOps {
    enum Operation { case move, copy }

    struct Outcome {
        let source: URL
        let destination: URL?
        let operation: Operation
        let error: Error?
        var ok: Bool { error == nil && destination != nil }
    }

    /// Serial queue so concurrent copies never race for the same "ad 2" name.
    private static let copyQueue = DispatchQueue(label: "com.rihtim.fileops.copy", qos: .userInitiated)
    /// Same for network folders, so a server that is gone can't hold up local copies.
    private static let remoteQueue = DispatchQueue(label: "com.rihtim.fileops.remote", qos: .userInitiated)

    // MARK: - Drop

    /// Files dropped on a folder item. Default move (same volume) / copy (other volume); `copy` forces copy (⌥).
    /// Moves happen immediately; copies and anything on a network folder run in the background.
    /// Returns false if nothing could be done.
    @discardableResult
    static func drop(_ urls: [URL], onto folder: URL, copy: Bool) -> Bool {
        if ([folder] + urls).contains(where: { Volumes.isRemote($0.path) }) {
            remoteQueue.async { report(plan(urls, onto: folder, forceCopy: copy).flatMap { perform([$0.0], into: folder, operation: $0.1) }) }
            return true
        }
        let planned = plan(urls, onto: folder, forceCopy: copy)
        guard !planned.isEmpty else { return false }
        let moves = planned.filter { $0.1 == .move }.map { $0.0 }
        let copies = planned.filter { $0.1 == .copy }.map { $0.0 }
        if !copies.isEmpty {
            copyQueue.async { report(perform(copies, into: folder, operation: .copy)) }
        }
        return report(perform(moves, into: folder, operation: .move))
    }

    /// Beeps and logs when something failed; true when everything worked.
    @discardableResult
    private static func report(_ outcomes: [Outcome]) -> Bool {
        let failed = outcomes.filter { !$0.ok }
        guard !failed.isEmpty else { return true }
        failed.forEach { NSLog("Rıhtım: \($0.operation) failed \($0.source.path): \(String(describing: $0.error))") }
        DispatchQueue.main.async { NSSound.beep() }
        return false
    }

    #if DEV
    /// Synchronous move/copy following the drop rules (`drop` uses the same plan).
    static func transfer(_ urls: [URL], into folder: URL, forceCopy: Bool) -> [Outcome] {
        plan(urls, onto: folder, forceCopy: forceCopy).flatMap { perform([$0.0], into: folder, operation: $0.1) }
    }
    #endif

    /// The drag operation a drop would perform (for the cursor badge). `[]` = not allowed.
    static func proposedOperation(_ urls: [URL], onto folder: URL, copy: Bool) -> NSDragOperation {
        let planned = plan(urls, onto: folder, forceCopy: copy)
        guard !planned.isEmpty else { return [] }
        return planned.contains { $0.1 == .move } ? .move : .copy
    }

    private static func plan(_ urls: [URL], onto folder: URL, forceCopy: Bool) -> [(URL, Operation)] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { return [] }
        let dest = folder.standardizedFileURL.resolvingSymlinksInPath()
        var seen = Set<String>()
        var result: [(URL, Operation)] = []
        for raw in urls where raw.isFileURL {
            let src = raw.standardizedFileURL
            guard exists(src), seen.insert(src.path).inserted else { continue }
            let resolved = src.resolvingSymlinksInPath()
            // Never into itself or one of its own subfolders.
            if resolved.path == dest.path || dest.path.hasPrefix(resolved.path + "/") { continue }
            let op: Operation = (forceCopy || !sameVolume(src, dest)) ? .copy : .move
            let parent = src.deletingLastPathComponent().resolvingSymlinksInPath()
            if op == .move && parent.path == dest.path { continue } // already there
            result.append((src, op))
        }
        return result
    }

    private static func perform(_ urls: [URL], into folder: URL, operation: Operation) -> [Outcome] {
        let fm = FileManager.default
        defer { ItemResolver.expire() }
        return urls.map { src in
            let target = uniqueDestination(for: src, in: folder)
            do {
                switch operation {
                case .move: try fm.moveItem(at: src, to: target)
                case .copy: try fm.copyItem(at: src, to: target)
                }
                return Outcome(source: src, destination: target, operation: operation, error: nil)
            } catch {
                return Outcome(source: src, destination: nil, operation: operation, error: error)
            }
        }
    }

    // MARK: - Names

    /// "ad.ext" → first free of "ad.ext", "ad 2.ext", "ad 3.ext" … (packages like "X.app" → "X 2.app").
    static func uniqueDestination(for source: URL, in folder: URL) -> URL {
        let name = source.lastPathComponent
        let first = folder.appendingPathComponent(name)
        guard exists(first) else { return first }

        let values = try? source.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let plainFolder = values?.isDirectory == true && values?.isPackage != true
        var base = name
        var ext = ""
        let e = (name as NSString).pathExtension
        // Plain folders and dot-files (".zshrc") keep the whole name as the base.
        if !plainFolder, !e.isEmpty, e.count <= 12, !(name.hasPrefix(".") && name.dropFirst().firstIndex(of: ".") == nil) {
            ext = e
            base = (name as NSString).deletingPathExtension
        }
        // "ad 2" + collision → "ad 3" (Finder keeps counting instead of "ad 2 2").
        var n = 2
        if let r = base.range(of: #" (\d+)$"#, options: .regularExpression),
           let num = Int(base[r].dropFirst()), num >= 2, num < 10_000 {
            n = num + 1
            base = String(base[..<r.lowerBound])
        }
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let u = folder.appendingPathComponent(candidate)
            if !exists(u) { return u }
            n += 1
        }
    }

    /// true also for broken symlinks (so we never overwrite one).
    static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let ka = (try? a.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        let kb = (try? b.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        guard let ka, let kb else { return false }
        return ka.isEqual(kb)
    }

    // MARK: - Open

    /// Click on an app/file item.
    static func open(_ item: DockItem) {
        guard let u = item.url else { return }
        open(u)
    }

    /// Opens a file with its default app; apps are launched, or activated (with a reopen, like the Dock) if running.
    static func open(_ url: URL) {
        if isApplication(url) {
            openApplication(url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    static func isApplication(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "app" { return true }
        let v = try? url.resourceValues(forKeys: [.contentTypeKey])
        return v?.contentType?.conforms(to: .applicationBundle) == true
    }

    static func openApplication(_ url: URL) {
        if let id = Bundle(url: url)?.bundleIdentifier,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            if running.isHidden { running.unhide() }
            running.activate(options: [.activateAllWindows])
        }
        // Launches it, or sends the "reopen" event to a running app so a window appears.
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error { NSLog("Rıhtım: could not open app \(url.path): \(error)") }
        }
    }

    static func open(_ urls: [URL], withApplicationAt app: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: config, completionHandler: nil)
    }

    static func revealInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Copies the POSIX path(s), one per line, as plain text (like Finder's "Copy as Pathname").
    static func copyPaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    static func copyToPasteboard(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
    }

    // MARK: - Trash

    private static let trashSound: NSSound? = {
        let p = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/finder/move to trash.aif"
        return FileManager.default.fileExists(atPath: p) ? NSSound(contentsOfFile: p, byReference: true) : nil
    }()

    /// Moves to the Trash (reversible) with Finder's sound.
    static func trash(_ urls: [URL], completion: ((Bool) -> Void)? = nil) {
        guard !urls.isEmpty else { completion?(false); return }
        NSWorkspace.shared.recycle(urls) { moved, error in
            ItemResolver.expire()
            DispatchQueue.main.async {
                if error == nil, !moved.isEmpty {
                    trashSound?.stop()
                    trashSound?.play()
                } else {
                    NSSound.beep()
                    if let error { NSLog("Rıhtım: trash failed: \(error)") }
                }
                completion?(error == nil)
            }
        }
    }
}
