import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusMenu: StatusMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One copy at a time (ignored for isolated test runs with RIHTIM_CONFIG_DIR).
        if ProcessInfo.processInfo.environment["RIHTIM_CONFIG_DIR"] == nil,
           let me = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: me).count > 1 {
            NSApp.terminate(nil)
            return
        }

        ConfigStore.shared.load()
        let isFirstRun = !ConfigStore.shared.settings.firstRunDone
        if isFirstRun {
            FirstRun.setUp()
        }

        statusMenu = StatusMenu()
        DockManager.shared.start()
        if isFirstRun { Onboarding.show() }
        #if DEV
        handleDebugArguments()
        #endif
    }

    /// Clicking the app again in Finder/Launchpad opens Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        ConfigStore.shared.saveNow()
    }

    #if DEV
    /// Developer flags for visual checks:
    ///   --settings              open the settings window
    ///   --show-dock             slide all docks in and keep them visible
    ///   --preview-folder PATH   open the folder grid for PATH (no dock needed)
    ///   --search                open the search panel
    ///   --widget-gallery        window with every widget (for screenshots)
    private func handleDebugArguments() {
        let a = CommandLine.arguments
        if a.contains("--settings") { SettingsWindowController.shared.show() }
        if a.contains("--show-dock") { DockManager.shared.pinVisibleForDebug() }
        if a.contains("--search") { SearchController.shared.show() }
        if a.contains("--widget-gallery") { WidgetGallery.show() }
        if a.contains("--music-test") { MusicWidgets.debugShow() }
        if let i = a.firstIndex(of: "--preview-folder"), i + 1 < a.count {
            let url = URL(fileURLWithPath: a[i + 1])
            let item = DockItem(kind: .folder, url: url)
            let screen = NSScreen.main ?? NSScreen.screens[0]
            let f = screen.visibleFrame
            let anchor = NSRect(x: f.minX + 8, y: f.midY - 30, width: 60, height: 60)
            FolderPreviewController.shared.show(item: item, anchor: anchor, edge: .left, screen: screen)
        }
    }
    #endif
}
