import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, docks, widgets, profiles, shortcuts, desktop, backup, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("Genel", "General")
        case .appearance: return L("Görünüm", "Appearance")
        case .docks: return L("Dock'lar", "Docks")
        case .widgets: return L("Eklentiler", "Widgets")
        case .profiles: return L("Profiller", "Profiles")
        case .shortcuts: return L("Kısayollar", "Shortcuts")
        case .desktop: return L("Masaüstü", "Desktop")
        case .backup: return L("Yedek ve sıfırlama", "Backup & reset")
        case .about: return L("Hakkında", "About")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "paintpalette.fill"
        case .docks: return "dock.rectangle"
        case .widgets: return "puzzlepiece.extension.fill"
        case .profiles: return "square.stack.3d.up.fill"
        case .shortcuts: return "command"
        case .desktop: return "menubar.dock.rectangle"
        case .backup: return "clock.arrow.circlepath"
        case .about: return "info"
        }
    }

    var color: Color {
        switch self {
        case .general, .about: return .gray
        case .appearance: return .pink
        case .docks: return .blue
        case .widgets: return .purple
        case .profiles: return .orange
        case .shortcuts: return .indigo
        case .desktop: return .teal
        case .backup: return .green
        }
    }
}

/// OWNER: UI agent (D). Native settings window: a sidebar with search (like System Settings) next to
/// SwiftUI forms. Every change goes straight to ConfigStore, so it applies live.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private var observer: NSObjectProtocol?
    private let model = SettingsModel.shared

    var settingsWindow: NSWindow? { window }

    func show() { show(tab: nil) }

    /// Opens (or brings forward) the window. `RIHTIM_SETTINGS_TAB=docks` picks a tab for visual checks.
    func show(tab: SettingsTab?, selectDock: UUID? = nil) {
        if window == nil { build() }
        guard let window else { return }
        let envTab = ProcessInfo.processInfo.environment["RIHTIM_SETTINGS_TAB"].flatMap(SettingsTab.init(rawValue:))
        if let t = tab ?? (window.isVisible ? nil : envTab) { model.open(t) }
        if let selectDock { model.selectedDockID = selectDock }
        model.refreshLaunchState()
        #if DEV
        UISelfTest.applyScrollRequest(window)
        #endif
        if ProcessInfo.processInfo.environment["RIHTIM_QUIET"] == "1" {
            window.orderFrontRegardless()
        } else {
            // Show in the Dock / ⌘-Tab while settings are open; back to accessory on close.
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func close() { window?.performClose(nil) }

    private func build() {
        let side = NSHostingController(rootView: SettingsSidebar().environmentObject(model))
        let detail = NSHostingController(rootView: SettingsDetailView().environmentObject(model))
        side.sizingOptions = []
        detail.sizingOptions = []

        let split = NSSplitViewController()
        let sideItem = NSSplitViewItem(sidebarWithViewController: side)
        sideItem.minimumThickness = 200
        sideItem.maximumThickness = 240
        sideItem.canCollapse = false
        let detailItem = NSSplitViewItem(viewController: detail)
        detailItem.minimumThickness = 560
        split.addSplitViewItem(sideItem)
        split.addSplitViewItem(detailItem)

        let w = NSWindow(contentViewController: split)
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.toolbar = NSToolbar()
        w.toolbarStyle = .unified
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentMinSize = NSSize(width: 780, height: 480)
        let room = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.height ?? 800
        w.setContentSize(NSSize(width: 900, height: min(700, room - 60)))
        w.center()
        if !UIActions.isDryRun { w.setFrameAutosaveName("RihtimSettingsWindow") }
        w.title = model.tab.title
        window = w
        // Section or language changes.
        observer = NotificationCenter.default.addObserver(forName: .rihtimSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateTitle()
        }
        model.onTabChange = { [weak self] in self?.updateTitle() }
    }

    private func updateTitle() {
        if window?.title != model.tab.title { window?.title = model.tab.title }
    }

    func windowWillClose(_ notification: Notification) {
        model.flush()
        ConfigStore.shared.saveNow()
        if ProcessInfo.processInfo.environment["RIHTIM_QUIET"] != "1" {
            DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

struct SettingsDetailView: View {
    @EnvironmentObject var m: SettingsModel

    var body: some View {
        Group {
            switch m.tab {
            case .general: GeneralSettingsView()
            case .appearance: AppearanceSettingsView()
            case .docks: DocksSettingsView()
            case .widgets: WidgetLibraryView()
            case .profiles: ProfilesSettingsView()
            case .shortcuts: ShortcutsSettingsView()
            case .desktop: DesktopSettingsView()
            case .backup: BackupSettingsView()
            case .about: AboutSettingsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The three global shortcuts.
enum HotKeyAction: CaseIterable {
    case toggle, search, profile

    var keyPath: WritableKeyPath<AppSettings, HotKeyDef?> {
        switch self {
        case .toggle: return \.toggleHotKey
        case .search: return \.searchHotKey
        case .profile: return \.profileHotKey
        }
    }

    var title: String {
        switch self {
        case .toggle: return L("Dock'ları göster/gizle", "Show/hide docks")
        case .search: return L("Dosya ara", "Search files")
        case .profile: return L("Sonraki profile geç", "Switch to next profile")
        }
    }
}

/// Holds what a continuous control shows until the coalesced write lands, so a tick redraws only the
/// control itself. Use with `bindSmooth` / `bindDockSmooth`.
struct Draft<Value: Equatable, Control: View>: View {
    @Binding var value: Value
    @ViewBuilder let control: (Binding<Value>) -> Control
    @State private var draft: Value?

    init(_ value: Binding<Value>, @ViewBuilder control: @escaping (Binding<Value>) -> Control) {
        _value = value
        self.control = control
    }

    var body: some View {
        control(Binding(get: { draft ?? value }, set: { v in
            guard v != draft ?? value else { return }
            draft = v
            value = v
        }))
        // Written, or changed from elsewhere (reset, menu): show the stored value again.
        .onChange(of: value) { _, _ in if !SettingsModel.shared.hasPending { draft = nil } }
    }
}

/// Observable mirror of `ConfigStore.shared.settings` for the SwiftUI forms.
/// Reads come from the mirror, writes go through `ConfigStore.shared.update`.
final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()

    @Published private(set) var settings: AppSettings
    @Published var tab: SettingsTab = .general { didSet { if tab != oldValue { refusedHotKey = nil; onTabChange?() } } }
    /// Setting to scroll to and highlight (search results). Cleared by the page that shows it.
    @Published var focus: String?
    @Published var selectedDockID: UUID?
    /// Target dock in the widget library (nil = first enabled dock).
    @Published var libraryDockID: UUID?
    /// Set to open the "new app group" sheet in the widget library (menu bar → Uygulama grubu…).
    @Published var wantsGroupEditor = false
    /// The last recorded shortcut that was refused because another action already uses it.
    @Published private(set) var refusedHotKey: (action: HotKeyAction, owner: HotKeyAction, key: HotKeyDef)?
    @Published private(set) var launch: LaunchAtLogin.State
    @Published var launchError: String?
    var onTabChange: (() -> Void)?
    private var observers: [NSObjectProtocol] = []

    private init() {
        settings = ConfigStore.shared.settings
        launch = LaunchAtLogin.current
        selectedDockID = settings.docks.first?.id
        observers = [
            NotificationCenter.default.addObserver(forName: .rihtimSettingsChanged, object: nil, queue: .main) { [weak self] _ in
                self?.reload()
            },
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, !self.pending.isEmpty else { return }
                self.flush()
                ConfigStore.shared.saveNow()
            },
        ]
    }

    private func reload() {
        settings = ConfigStore.shared.settings
        if selectedDockID == nil || !settings.docks.contains(where: { $0.id == selectedDockID }) {
            selectedDockID = settings.docks.first?.id
        }
    }

    func open(_ t: SettingsTab, focus id: String? = nil) {
        tab = t
        focus = id
    }

    func bind<T>(_ kp: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: kp] },
                set: { v in ConfigStore.shared.update { $0[keyPath: kp] = v } })
    }

    func dock(_ id: UUID) -> DockDef? { settings.docks.first { $0.id == id } }

    func bindDock<T>(_ id: UUID, _ kp: WritableKeyPath<DockDef, T>, fallback: T) -> Binding<T> {
        Binding(get: { self.dock(id)?[keyPath: kp] ?? fallback },
                set: { v in ConfigStore.shared.updateDock(id) { $0[keyPath: kp] = v } })
    }

    // MARK: Continuous controls (sliders, colour well, typing)

    /// Every store write redraws the docks and this window, so controls that fire on every tick keep
    /// their value in `Draft` and write at most every `writeInterval`. The last value is always written.
    static let writeInterval = 0.12
    private var pending: [(key: AnyHashable, change: (inout AppSettings) -> Void)] = []
    private var flushScheduled = false
    var hasPending: Bool { !pending.isEmpty }

    func bindSmooth<T: Equatable>(_ kp: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: kp] },
                set: { v in self.writeSoon(AnyHashable(kp)) { $0[keyPath: kp] = v } })
    }

    func bindDockSmooth<T: Equatable>(_ id: UUID, _ kp: WritableKeyPath<DockDef, T>, fallback: T) -> Binding<T> {
        Binding(get: { self.dock(id)?[keyPath: kp] ?? fallback },
                set: { v in
                    self.writeSoon([AnyHashable(id), AnyHashable(kp)]) { s in
                        if let i = s.docks.firstIndex(where: { $0.id == id }) { s.docks[i][keyPath: kp] = v }
                    }
                })
    }

    private func writeSoon(_ key: AnyHashable, _ change: @escaping (inout AppSettings) -> Void) {
        pending.removeAll { $0.key == key }
        pending.append((key, change))
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.writeInterval) { [weak self] in
            self?.flushScheduled = false
            self?.flush()
        }
    }

    /// Writes what the continuous controls still hold. Call before replacing docks or closing.
    func flush() {
        guard !pending.isEmpty else { return }
        let changes = pending
        pending = []
        ConfigStore.shared.update { s in for p in changes { p.change(&s) } }
    }

    // MARK: Shortcuts

    /// Refuses a combination another action already uses (`refusedHotKey` explains it in the form).
    func bindHotKey(_ action: HotKeyAction) -> Binding<HotKeyDef?> {
        Binding(get: { self.settings[keyPath: action.keyPath] },
                set: { v in
                    if let v, let owner = HotKeyAction.allCases.first(where: { $0 != action && self.settings[keyPath: $0.keyPath] == v }) {
                        self.refusedHotKey = (action, owner, v)
                        NSSound.beep()
                        return
                    }
                    self.refusedHotKey = nil
                    ConfigStore.shared.update { $0[keyPath: action.keyPath] = v }
                })
    }

    func refreshLaunchState() { launch = LaunchAtLogin.current }

    func setLaunchAtLogin(_ on: Bool) {
        launchError = LaunchAtLogin.set(on)
        refreshLaunchState()
    }
}
