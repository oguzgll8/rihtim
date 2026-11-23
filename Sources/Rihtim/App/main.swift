import AppKit

// CLI modes used by the build and for visual checks (no UI is started for these).
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
    exit(AppIcon.renderPNG(to: URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
