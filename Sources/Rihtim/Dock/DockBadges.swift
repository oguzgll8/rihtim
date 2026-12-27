import AppKit

/// Experimental app notification badges without any permission: LaunchServices keeps the Dock
/// badge text of every app as `StatusLabel`, readable with `lsappinfo info -only StatusLabel <id>`
/// (prints e.g. `"StatusLabel"={ "label"="60" }`, or `[ NULL ]` when there is none).
///
/// Polls every ~10 s, only while some dock is on screen and `settings.showBadges` is on, with one
/// subprocess for all apps, off the main thread. Nothing runs while every dock is hidden.
final class DockBadgeMonitor {
    static let shared = DockBadgeMonitor()

    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.rihtim.badges", qos: .utility)
    private var busy = false
    /// bundle id → badge text, from the last poll.
    private(set) var current: [String: String] = [:]
    #if DEV
    private(set) var polls = 0
    #endif

    var isActive: Bool { timer != nil }

    func labels(enabled: Bool) -> [String: String] { enabled ? current : [:] }

    func setActive(_ on: Bool) {
        if on {
            guard timer == nil else { return }
            poll()
            let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.poll() }
            t.tolerance = 2
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Clears every badge (setting turned off).
    func clear() {
        current = [:]
        DockManager.shared.applyBadges([:])
    }

    func poll() {
        guard !busy else { return }
        let ids = Array(Set(DockManager.shared.badgeCandidates()))
        guard !ids.isEmpty else {
            if !current.isEmpty { current = [:]; DockManager.shared.applyBadges([:]) }
            return
        }
        busy = true
        queue.async { [weak self] in
            let out = DockBadgeMonitor.readLabels(ids)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                #if DEV
                self.polls += 1
                #endif
                guard self.isActive, let out else { return }
                if out != self.current {
                    self.current = out
                    DockManager.shared.applyBadges(out)
                }
            }
        }
    }

    /// Labels of all `ids` from a single `lsappinfo` run; nil when it failed or hung (killed after 3 s).
    static func readLabels(_ ids: [String], tool: String = "/usr/bin/lsappinfo") -> [String: String]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ids.flatMap { ["info", "-only", "bundleID", "-only", "StatusLabel", $0] }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let watchdog = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        watchdog.cancel()
        return p.terminationReason == .exit ? parse(String(decoding: data, as: UTF8.self)) : nil
    }

    /// `"CFBundleIdentifier"="com.x"` + `"StatusLabel"={ "label"="60" }` → ["com.x": "60"]; NULL / empty → left out.
    /// (An app that isn't running repeats the previous app's lines, hence the id in the output.)
    static func parse(_ output: String) -> [String: String] {
        var labels: [String: String] = [:]
        for m in output.matches(of: #/"CFBundleIdentifier"="([^"]+)"\s*"StatusLabel"=\{ "label"="([^"]*)"/#) {
            let text = m.2.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { labels[String(m.1)] = text }
        }
        return labels
    }
}
