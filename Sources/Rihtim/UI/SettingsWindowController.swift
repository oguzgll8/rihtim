import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, docks, widgets, desktop, about

    var title: String {
        switch self {
        case .general: return L("Genel", "General")
        case .docks: return L("Dock'lar", "Docks")
        case .widgets: return L("Eklentiler", "Widgets")
        case .desktop: return L("Masaüstü", "Desktop")
        case .about: return L("Hakkında", "About")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .docks: return "dock.rectangle"
        case .widgets: return "puzzlepiece.extension"
        case .desktop: return "menubar.dock.rectangle"
        case .about: return "info.circle"
        }
    }
}

/// OWNER: UI agent (D). Native settings window: toolbar tabs (like Finder / Safari settings)
/// hosting SwiftUI forms. Every change goes straight to ConfigStore, so it applies live.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private var tabs: NSTabViewController?
    private var observer: NSObjectProtocol?
    private let model = SettingsModel.shared

    var settingsWindow: NSWindow? { window }

    func show() { show(tab: nil) }

    /// Opens (or brings forward) the window. `RIHTIM_SETTINGS_TAB=docks` picks a tab for visual checks.
    func show(tab: SettingsTab?, selectDock: UUID? = nil) {
        if window == nil { build() }
        guard let window, let tabs else { return }
        let envTab = ProcessInfo.processInfo.environment["RIHTIM_SETTINGS_TAB"].flatMap(SettingsTab.init(rawValue:))
        if let t = tab ?? (window.isVisible ? nil : envTab), let i = SettingsTab.allCases.firstIndex(of: t) {
            tabs.selectedTabViewItemIndex = i
        }
        if let selectDock { model.selectedDockID = selectDock }
        model.refreshLaunchState()
        if !window.isVisible { window.center() }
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
        let tc = NSTabViewController()
        tc.tabStyle = .toolbar
        tc.transitionOptions = [.crossfade, .allowUserInteraction]
        for tab in SettingsTab.allCases {
            let root: AnyView
            switch tab {
            case .general: root = AnyView(GeneralSettingsView())
            case .docks: root = AnyView(DocksSettingsView())
            case .widgets: root = AnyView(WidgetLibraryView())
            case .desktop: root = AnyView(DesktopSettingsView())
            case .about: root = AnyView(AboutSettingsView())
            }
            let hc = NSHostingController(rootView: AnyView(root.environmentObject(model)))
            hc.sizingOptions = [.preferredContentSize]
            hc.title = tab.title
            let item = NSTabViewItem(viewController: hc)
            item.label = tab.title
            item.identifier = tab.rawValue
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tc.addTabViewItem(item)
        }
        let w = NSWindow(contentViewController: tc)
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.toolbarStyle = .preference
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setFrameAutosaveName("RihtimSettings")
        window = w
        tabs = tc
        observer = NotificationCenter.default.addObserver(forName: .rihtimSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.relabel()
        }
    }

    /// Language can change while the window is open.
    private func relabel() {
        guard let tabs else { return }
        for (i, tab) in SettingsTab.allCases.enumerated() where i < tabs.tabViewItems.count {
            let item = tabs.tabViewItems[i]
            if item.label != tab.title {
                item.label = tab.title
                item.viewController?.title = tab.title
            }
        }
        let i = tabs.selectedTabViewItemIndex
        if i >= 0, i < SettingsTab.allCases.count { window?.title = SettingsTab.allCases[i].title }
    }

    func windowWillClose(_ notification: Notification) {
        ConfigStore.shared.saveNow()
        if ProcessInfo.processInfo.environment["RIHTIM_QUIET"] != "1" {
            DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

/// Observable mirror of `ConfigStore.shared.settings` for the SwiftUI forms.
/// Reads come from the mirror, writes go through `ConfigStore.shared.update`.
final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()

    @Published private(set) var settings: AppSettings
    @Published var selectedDockID: UUID?
    /// Target dock in the widget library (nil = first enabled dock).
    @Published var libraryDockID: UUID?
    /// Set to open the "new app group" sheet in the widget library (menu bar → Uygulama grubu…).
    @Published var wantsGroupEditor = false
    @Published private(set) var launch: LaunchAtLogin.State
    @Published var launchError: String?
    private var observer: NSObjectProtocol?

    private init() {
        settings = ConfigStore.shared.settings
        launch = LaunchAtLogin.current
        selectedDockID = settings.docks.first?.id
        observer = NotificationCenter.default.addObserver(forName: .rihtimSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    private func reload() {
        settings = ConfigStore.shared.settings
        if selectedDockID == nil || !settings.docks.contains(where: { $0.id == selectedDockID }) {
            selectedDockID = settings.docks.first?.id
        }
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

    /// Shortcut binding that refuses to give both actions the same combination.
    func bindHotKey(_ kp: WritableKeyPath<AppSettings, HotKeyDef?>, other: KeyPath<AppSettings, HotKeyDef?>) -> Binding<HotKeyDef?> {
        Binding(get: { self.settings[keyPath: kp] },
                set: { v in
                    if let v, v == self.settings[keyPath: other] { NSSound.beep(); return }
                    ConfigStore.shared.update { $0[keyPath: kp] = v }
                })
    }

    func refreshLaunchState() { launch = LaunchAtLogin.current }

    func setLaunchAtLogin(_ on: Bool) {
        launchError = LaunchAtLogin.set(on)
        refreshLaunchState()
    }
}
