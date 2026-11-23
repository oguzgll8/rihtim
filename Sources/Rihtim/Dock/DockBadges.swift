import AppKit

/// Experimental app notification badges without any permission: LaunchServices keeps the Dock
/// badge text of every app as `StatusLabel`, readable with `lsappinfo info -only StatusLabel <id>`
/// (prints e.g. `"StatusLabel"={ "label"="60" }`, or `[ NULL ]` / nothing when there is none).
///
/// Polls every ~10 s, only while some dock is on screen and `settings.showBadges` is on; the
/// subprocesses run off the main thread. Nothing runs while every dock is hidden.
final class DockBadgeMonitor {
    static let shared = DockBadgeMonitor()

    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.rihtim.badges", qos: .utility)
    private var busy = false
    /// bundle id → badge text, from the last poll.
    private(set) var current: [String: String] = [:]
    private(set) var polls = 0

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
            var out: [String: String] = [:]
            for id in ids { if let l = DockBadgeMonitor.statusLabel(bundleID: id) { out[id] = l } }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.polls += 1
                guard self.isActive else { return }
                if out != self.current {
                    self.current = out
                    DockManager.shared.applyBadges(out)
                }
            }
        }
    }

    static func statusLabel(bundleID: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
        p.arguments = ["info", "-only", "StatusLabel", bundleID]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// `"StatusLabel"={ "label"="60" }` → "60"; NULL / empty → nil.
    static func parse(_ output: String) -> String? {
        guard let r = output.range(of: #""label"="([^"]*)""#, options: .regularExpression) else { return nil }
        let value = output[r].dropFirst("\"label\"=\"".count).dropLast()
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
