import AppKit

// Shared data model. Owned by the integrator; module agents may ADD fields, always decoded
// with `decodeIfPresent` + a default so older config files keep loading.

enum DockEdge: String, Codable, CaseIterable {
    case left, right, top, bottom

    var isVertical: Bool { self == .left || self == .right }
}

enum ItemKind: String, Codable {
    case folder      // a Finder folder: click opens the contents grid
    case file        // any document: click opens it
    case app         // an .app bundle: click launches / activates it
    case shelf       // the temporary holding area (one per dock at most)
    case separator   // visual divider
    case widget      // live widget (music, clock, battery…) — see `DockItem.widget`
    case group       // several apps/files under one icon — see `DockItem.children`
    case runningApps // inline section listing the apps that are currently open
}

/// Kinds that don't point at a file on disk.
extension ItemKind {
    var isVirtual: Bool { [.shelf, .separator, .widget, .group, .runningApps].contains(self) }
}

enum WidgetType: String, Codable, CaseIterable {
    case music      // now playing (Spotify, Music, browsers…) with controls
    case clock      // time (+ date)
    case date       // live calendar icon: weekday + day number
    case battery
    case cpu
    case memory
    case timer      // countdown / Pomodoro
    case link       // web address shortcut with the site's icon
    case weather    // city typed by the user (Open-Meteo, no key, no location permission)
    case calendar   // next event + join button (EventKit, asks Calendar access once)
}

/// A widget item's type and its per-widget options (all strings, so the model stays simple).
/// Known option keys: link: "url"; weather: "city", "lat", "lon"; clock: "24h" ("1"/"0"), "seconds";
/// timer: "minutes" (default 25), "break" (default 5).
struct WidgetSpec: Codable, Hashable {
    var type: WidgetType
    var options: [String: String] = [:]
}

struct DockItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var kind: ItemKind
    /// Absolute filesystem path (empty for shelf/separator).
    var path: String = ""
    /// Bookmark so the item survives the target being moved/renamed.
    var bookmark: Data?
    /// Optional user-chosen label.
    var customName: String?
    /// kind == .widget
    var widget: WidgetSpec?
    /// kind == .group: the apps/files inside (each a normal .app/.file/.folder item).
    var children: [DockItem]?

    init(widget: WidgetSpec) {
        self.kind = .widget
        self.widget = widget
    }

    init(groupNamed name: String, children: [DockItem]) {
        self.kind = .group
        self.customName = name
        self.children = children
    }

    init(kind: ItemKind, url: URL? = nil, customName: String? = nil) {
        self.kind = kind
        if let url {
            self.path = url.path
            self.bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        self.customName = customName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(ItemKind.self, forKey: .kind)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
        customName = try c.decodeIfPresent(String.self, forKey: .customName)
        widget = try c.decodeIfPresent(WidgetSpec.self, forKey: .widget)
        children = try c.decodeIfPresent([DockItem].self, forKey: .children)
    }

    private var target: ItemTarget { ItemResolver.target(path: path, bookmark: bookmark) }

    /// Follows moves/renames through the bookmark, falls back to the stored path (see `ItemResolver`).
    var url: URL? { kind.isVirtual ? nil : target.url }

    var exists: Bool { kind.isVirtual || target.exists }

    /// kind == .app
    var bundleID: String? {
        let t = target
        return t.bundleID ?? t.url.flatMap { Volumes.isRemote($0.path) ? nil : Bundle(url: $0)?.bundleIdentifier }
    }

    var displayName: String {
        if let customName, !customName.isEmpty { return customName }
        switch kind {
        case .shelf: return L("Raf", "Shelf")
        case .separator: return ""
        case .widget: return widget?.type.title ?? ""
        case .group: return L("Grup", "Group")
        case .runningApps: return L("Açık uygulamalar", "Open Apps")
        default:
            let t = target
            return t.url == nil ? path : t.name
        }
    }

    /// The real macOS icon (Finder folder, app icon, document icon) for this item.
    var icon: NSImage {
        switch kind {
        case .shelf:
            return NSImage(systemSymbolName: "tray.full", accessibilityDescription: displayName) ?? NSImage()
        case .separator, .runningApps:
            return NSImage()
        case .widget:
            return NSImage(systemSymbolName: widget?.type.symbol ?? "square", accessibilityDescription: displayName) ?? NSImage()
        case .group:
            return NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: displayName) ?? NSImage()
        default:
            let t = target
            if let icon = t.icon { return icon }
            guard let u = t.url, t.exists, !Volumes.isRemote(u.path) else { return NSWorkspace.shared.icon(for: .folder) }
            return NSWorkspace.shared.icon(forFile: u.path)
        }
    }
}

struct DockDef: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var edge: DockEdge = .left
    /// Display identifier (`CGDirectDisplayID` as string). nil = main screen.
    var screenID: String?
    var items: [DockItem] = []
    var enabled: Bool = true
    /// true: hides off-screen and reveals when the mouse touches the edge.
    var autoHide: Bool = true
    var iconSize: Double = 52
    var hideInFullscreen: Bool = true
    /// Position along the edge, 0 = start (top/left), 0.5 = centered, 1 = end.
    var position: Double = 0.5
    /// Look of this dock only; nil fields follow the global settings.
    var style = DockStyle()

    init(name: String, edge: DockEdge = .left, items: [DockItem] = []) {
        self.name = name
        self.edge = edge
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Dock"
        edge = try c.decodeIfPresent(DockEdge.self, forKey: .edge) ?? .left
        screenID = try c.decodeIfPresent(String.self, forKey: .screenID)
        items = try c.decodeIfPresent([DockItem].self, forKey: .items) ?? []
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        autoHide = try c.decodeIfPresent(Bool.self, forKey: .autoHide) ?? true
        iconSize = try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? 52
        hideInFullscreen = try c.decodeIfPresent(Bool.self, forKey: .hideInFullscreen) ?? true
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? 0.5
        style = try c.decodeIfPresent(DockStyle.self, forKey: .style) ?? DockStyle()
    }
}

/// Per-dock look. Every field is optional: nil = use the global setting / theme default.
struct DockStyle: Codable, Hashable {
    var background: BackgroundStyle?
    /// "#RRGGBB"
    var tint: String?
    /// Strength of the background fill, 0…1.
    var opacity: Double?
    var cornerRadius: Double?
}

/// A named set of docks ("İş", "Ev"…). `AppSettings.docks` is always the live set; the active
/// profile's stored copy is refreshed when switching away (see Core/Profiles.swift).
struct DockProfile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var docks: [DockDef]
}

enum AppearanceMode: String, Codable, CaseIterable { case system, light, dark }
enum BackgroundStyle: String, Codable, CaseIterable { case glass, solid, clear }
enum LanguagePref: String, Codable, CaseIterable { case system, tr, en }
enum MotionSpeed: String, Codable, CaseIterable {
    case fast, standard, slow
    /// Multiplier for slide/fade durations.
    var factor: Double { self == .fast ? 0.6 : (self == .slow ? 1.6 : 1) }
}

struct HotKeyDef: Codable, Equatable {
    var keyCode: UInt32      // Carbon virtual key code
    var modifiers: UInt32    // Carbon modifier mask (cmdKey | optionKey ...)
}

struct AppSettings: Codable {
    /// 2: a missing hot key means "cleared by the user" (older files: use the default).
    var schemaVersion = 2
    var docks: [DockDef] = []
    var appearance: AppearanceMode = .system
    var background: BackgroundStyle = .glass
    var language: LanguagePref = .system
    var showLabels: Bool = true
    var magnification: Bool = false
    /// Seconds the mouse must rest on the edge before the dock slides in.
    var revealDelay: Double = 0.12
    /// Seconds after the mouse leaves before the dock slides out.
    var hideDelay: Double = 0.6
    /// Toggle all docks. Default ⌥⌘D (keyCode 2 = D, cmdKey|optionKey = 0x0100|0x0800).
    var toggleHotKey: HotKeyDef? = HotKeyDef(keyCode: 2, modifiers: 0x0100 | 0x0800)
    /// Search across dock folders. Default ⌥⌘F (keyCode 3 = F).
    var searchHotKey: HotKeyDef? = HotKeyDef(keyCode: 3, modifiers: 0x0100 | 0x0800)
    /// Switch to the next profile. No default.
    var profileHotKey: HotKeyDef?
    var profiles: [DockProfile] = []
    var activeProfileID: UUID?
    var launchAtLogin: Bool = false
    /// Whether Sidepier has turned off Finder desktop icons (so it can restore them).
    var hideDesktopIcons: Bool = false
    /// Items added to a dock straight from the Desktop are moved into ~/Sidepier (desktop stays clean).
    var moveDesktopDrops: Bool = true
    /// Reveal/hide animation speed preset.
    var motionSpeed: MotionSpeed = .standard
    /// A dock revealed by the hot key hides again after this many seconds if the pointer never
    /// visits it (0 = stays until toggled).
    var hotKeyAutoHideAfter: Double = 4
    /// Show app notification badges (experimental, no permission; may not work for every app).
    var showBadges: Bool = true
    /// Paths currently parked on the shelf.
    var shelfPaths: [String] = []
    var firstRunDone: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        let cleared = (try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1) >= 2
        docks = try c.decodeIfPresent([DockDef].self, forKey: .docks) ?? d.docks
        appearance = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? d.appearance
        background = try c.decodeIfPresent(BackgroundStyle.self, forKey: .background) ?? d.background
        language = try c.decodeIfPresent(LanguagePref.self, forKey: .language) ?? d.language
        showLabels = try c.decodeIfPresent(Bool.self, forKey: .showLabels) ?? d.showLabels
        magnification = try c.decodeIfPresent(Bool.self, forKey: .magnification) ?? d.magnification
        revealDelay = try c.decodeIfPresent(Double.self, forKey: .revealDelay) ?? d.revealDelay
        hideDelay = try c.decodeIfPresent(Double.self, forKey: .hideDelay) ?? d.hideDelay
        toggleHotKey = try c.decodeIfPresent(HotKeyDef.self, forKey: .toggleHotKey) ?? (cleared ? nil : d.toggleHotKey)
        searchHotKey = try c.decodeIfPresent(HotKeyDef.self, forKey: .searchHotKey) ?? (cleared ? nil : d.searchHotKey)
        profileHotKey = try c.decodeIfPresent(HotKeyDef.self, forKey: .profileHotKey)
        profiles = try c.decodeIfPresent([DockProfile].self, forKey: .profiles) ?? []
        activeProfileID = try c.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        hideDesktopIcons = try c.decodeIfPresent(Bool.self, forKey: .hideDesktopIcons) ?? d.hideDesktopIcons
        moveDesktopDrops = try c.decodeIfPresent(Bool.self, forKey: .moveDesktopDrops) ?? d.moveDesktopDrops
        motionSpeed = try c.decodeIfPresent(MotionSpeed.self, forKey: .motionSpeed) ?? d.motionSpeed
        hotKeyAutoHideAfter = try c.decodeIfPresent(Double.self, forKey: .hotKeyAutoHideAfter) ?? d.hotKeyAutoHideAfter
        showBadges = try c.decodeIfPresent(Bool.self, forKey: .showBadges) ?? d.showBadges
        shelfPaths = try c.decodeIfPresent([String].self, forKey: .shelfPaths) ?? d.shelfPaths
        firstRunDone = try c.decodeIfPresent(Bool.self, forKey: .firstRunDone) ?? d.firstRunDone
    }
}

extension Notification.Name {
    /// Posted (main thread) after `ConfigStore.shared.settings` changes. `object` is nil.
    static let rihtimSettingsChanged = Notification.Name("RihtimSettingsChanged")
    /// Posted (main thread) when a background look-up of a network item changed; `object` = the item's stored path.
    static let rihtimItemResolved = Notification.Name("RihtimItemResolved")
}
