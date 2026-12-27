import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// OWNER: Folder agent (C). Real Finder icons and Quick Look thumbnails, loaded off the main thread and cached.
final class IconLoader {
    static let shared = IconLoader()

    private let cache = NSCache<NSString, NSImage>()
    private var typeIcons: [String: NSImage] = [:]
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.rihtim.icons"
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        return q
    }()
    /// Callbacks waiting for the same key (cells asking twice while scrolling).
    private var waiting: [String: [(NSImage) -> Void]] = [:]

    init() { cache.countLimit = 1000 }   // a 64 pt Retina thumbnail is 64 KB

    private func key(_ e: FileEntry, _ points: CGFloat) -> String {
        "\(e.url.path)|\(Int(points))|\(e.modified?.timeIntervalSince1970 ?? 0)"
    }

    func cached(_ e: FileEntry, points: CGFloat) -> NSImage? {
        cache.object(forKey: key(e, points) as NSString)
    }

    /// Instant generic icon for the entry's type (shown until the real icon/thumbnail arrives).
    func placeholder(_ e: FileEntry) -> NSImage {
        let type: UTType = e.isFolder ? .folder : (e.contentType ?? .data)
        if let i = typeIcons[type.identifier] { return i }
        let i = NSWorkspace.shared.icon(for: type)
        typeIcons[type.identifier] = i
        return i
    }

    /// Loads the real icon (or thumbnail) and calls back on the main thread.
    func load(_ e: FileEntry, points: CGFloat, completion: @escaping (NSImage) -> Void) {
        let k = key(e, points)
        if let i = cache.object(forKey: k as NSString) { completion(i); return }
        if waiting[k] != nil { waiting[k]!.append(completion); return }
        waiting[k] = [completion]

        let finish: (NSImage) -> Void = { [weak self] img in
            DispatchQueue.main.async {
                guard let self else { return }
                self.cache.setObject(img, forKey: k as NSString)
                let cbs = self.waiting.removeValue(forKey: k) ?? []
                cbs.forEach { $0(img) }
            }
        }
        let path = e.url.path
        let iconOp = {
            let img = e.missing ? NSWorkspace.shared.icon(for: e.contentType ?? .data) : NSWorkspace.shared.icon(forFile: path)
            finish(img)
        }
        guard e.wantsThumbnail, !e.missing else {
            queue.addOperation(iconOp)
            return
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let req = QLThumbnailGenerator.Request(fileAt: e.url, size: CGSize(width: points, height: points),
                                               scale: scale, representationTypes: .thumbnail)
        req.iconMode = true // Finder-style decoration (page curl, film strip, border)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            if let rep {
                finish(rep.nsImage)
            } else {
                self?.queue.addOperation(iconOp)
            }
        }
    }
}
