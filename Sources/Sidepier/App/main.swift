import AppKit

// Used by scripts/build.sh (no UI is started) on the bare binary. The PNG goes to stdout, never to a path: started
// through a link, the finished app looks bare too, and could overwrite a file only Sidepier may touch.
let args = CommandLine.arguments
if Bundle.main.bundleIdentifier == nil, args.contains("--render-icon") {
    exit(AppIcon.writePNGToStdout() ? 0 : 1)
}

#if DEV
// Isolated self-test of the Desktop → ~/Sidepier move (needs RIHTIM_CONFIG_DIR + RIHTIM_TEST_* dirs).
if args.contains("--selftest-tidy"), DesktopTidy.testDir("RIHTIM_TEST_DESKTOP") != nil {
    ConfigStore.shared.load()
    let desk = DesktopImport.desktopURL
    let names = try! FileManager.default.contentsOfDirectory(atPath: desk.path).sorted()
    let moved = DesktopTidy.adopt(names.map { desk.appendingPathComponent($0) } + [URL(fileURLWithPath: "/Applications/Safari.app")])
    for u in moved { print("adopt →", u.path, "stored:", DesktopTidy.isStored(u)) }
    if let first = moved.first { print("putBack →", DesktopTidy.putBack(first)?.path ?? "nil") }
    exit(0)
}

// Isolated self-test: apply every layout preset (regression for the "Sol ve sağ" crash).
if args.contains("--selftest-preset"), ProcessInfo.processInfo.environment["RIHTIM_CONFIG_DIR"] != nil {
    ConfigStore.shared.load()
    for p in [EdgePreset.both, .left, .right, .both, .left] {
        p.apply()
        print(p.rawValue, "→", ConfigStore.shared.settings.docks.map { "\($0.name):\($0.edge.rawValue):\($0.enabled)" })
    }
    exit(0)
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
