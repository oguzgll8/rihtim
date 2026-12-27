import AppKit
import UniformTypeIdentifiers

/// OWNER: Folder agent (C). One row/cell in the folder grid, shelf or search results.
struct FileEntry: Hashable {
    let url: URL
    let name: String
    /// A directory you can navigate into (not a package such as .app).
    let isFolder: Bool
    let isPackage: Bool
    let modified: Date?
    let added: Date?
    let size: Int64?
    let kindName: String
    let contentType: UTType?
    var missing = false

    static func == (a: FileEntry, b: FileEntry) -> Bool { a.url == b.url && a.modified == b.modified && a.missing == b.missing }
    func hash(into h: inout Hasher) { h.combine(url) }

    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .localizedNameKey, .contentModificationDateKey,
        .addedToDirectoryDateKey, .fileSizeKey, .localizedTypeDescriptionKey, .contentTypeKey,
    ]

    init(url: URL, values v: URLResourceValues?) {
        self.url = url
        let isDir = v?.isDirectory ?? false
        isPackage = v?.isPackage ?? false
        isFolder = isDir && !isPackage
        name = v?.localizedName ?? FileManager.default.displayName(atPath: url.path)
        modified = v?.contentModificationDate
        added = v?.addedToDirectoryDate
        size = isDir ? nil : v?.fileSize.map(Int64.init)
        kindName = v?.localizedTypeDescription ?? ""
        contentType = v?.contentType
    }

    /// Entry for a single path (shelf); `missing` when the file is gone.
    static func make(_ url: URL) -> FileEntry {
        let v = try? url.resourceValues(forKeys: Set(resourceKeys))
        var e = FileEntry(url: url, values: v)
        e.missing = v == nil || !FileOps.exists(url)
        return e
    }

    /// Images, PDFs and movies get a real Quick Look thumbnail.
    var wantsThumbnail: Bool {
        guard let t = contentType, !isFolder else { return false }
        return t.conforms(to: .image) || t.conforms(to: .pdf) || t.conforms(to: .movie)
    }
}

enum SortKey: String, CaseIterable {
    case name, modified, added, kind, size

    var title: String {
        switch self {
        case .name: return L("Ad", "Name")
        case .modified: return L("Değiştirme tarihi", "Date Modified")
        case .added: return L("Eklenme tarihi", "Date Added")
        case .kind: return L("Tür", "Kind")
        case .size: return L("Boyut", "Size")
        }
    }

    /// Natural direction the first time a key is chosen (newest/biggest first for dates and size).
    var defaultAscending: Bool { self == .name || self == .kind }
}

struct SortOrder: Equatable {
    var key: SortKey = .name
    var ascending = true
}

enum FileListing {
    /// Reads a folder (no hidden files). Call off the main thread for big folders.
    static func load(_ folder: URL, sortedBy order: SortOrder? = nil) -> [FileEntry]? {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: FileEntry.resourceKeys,
                                                     options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return nil }
        let keys = Set(FileEntry.resourceKeys)
        let entries = urls.map { FileEntry(url: $0, values: try? $0.resourceValues(forKeys: keys)) }
        return order.map { sorted(entries, by: $0) } ?? entries
    }

    static func sorted(_ entries: [FileEntry], by order: SortOrder) -> [FileEntry] {
        func nameLess(_ a: FileEntry, _ b: FileEntry) -> Bool {
            a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        let asc = order.ascending
        return entries.sorted { a, b in
            switch order.key {
            case .name:
                return asc ? nameLess(a, b) : nameLess(b, a)
            case .modified, .added:
                let da = (order.key == .modified ? a.modified : a.added) ?? .distantPast
                let db = (order.key == .modified ? b.modified : b.added) ?? .distantPast
                if da == db { return nameLess(a, b) }
                return asc ? da < db : da > db
            case .kind:
                let c = a.kindName.localizedStandardCompare(b.kindName)
                if c == .orderedSame { return nameLess(a, b) }
                return asc ? c == .orderedAscending : c == .orderedDescending
            case .size:
                // Folders (no size) always last, like Finder.
                let sa = a.size ?? -1, sb = b.size ?? -1
                if sa == sb { return nameLess(a, b) }
                if sa < 0 { return false }
                if sb < 0 { return true }
                return asc ? sa < sb : sa > sb
            }
        }
    }

    /// Case- and diacritic-insensitive name filter ("i" finds "İ", "s" finds "ş").
    static func filter(_ entries: [FileEntry], query: String) -> [FileEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return entries }
        let locale = Formatters.locale
        return entries.filter { $0.name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil }
    }
}

enum Formatters {
    static var locale: Locale { Locale(identifier: Lang.isTurkish ? "tr_TR" : "en_US") }

    private static var dateFormatter: DateFormatter?
    private static var dateFormatterTurkish = false

    static func date(_ d: Date?) -> String {
        guard let d else { return "--" }
        if dateFormatter == nil || dateFormatterTurkish != Lang.isTurkish {
            let f = DateFormatter()
            f.locale = locale
            f.dateStyle = .medium
            f.timeStyle = .short
            f.doesRelativeDateFormatting = true
            dateFormatter = f
            dateFormatterTurkish = Lang.isTurkish
        }
        return dateFormatter!.string(from: d)
    }

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static func size(_ s: Int64?) -> String {
        guard let s else { return "--" }
        return byteFormatter.string(fromByteCount: s)
    }

    static func itemCount(_ n: Int) -> String {
        Lang.isTurkish ? "\(n) öğe" : (n == 1 ? "1 item" : "\(n) items")
    }

    /// "/Users/me/Desktop/x" → "~/Desktop/x".
    static func abbreviatedPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
