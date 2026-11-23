import AppKit

/// What is playing right now (one snapshot). Times are seconds.
struct NowPlayingInfo {
    var title: String
    var artist: String = ""
    var album: String = ""
    var artwork: NSImage?
    /// Changes whenever the artwork does (cheap identity for views).
    var artworkID = 0
    var duration: Double?
    /// Elapsed time at `timestamp`.
    var elapsed: Double?
    var timestamp: Date?
    var playing: Bool = false
    var rate: Double = 1
    /// The app that plays (for browsers: the browser, not the WebKit helper).
    var bundleID: String?

    /// Elapsed time interpolated to `now`, clamped to the duration.
    func elapsed(at now: Date) -> Double? {
        guard var e = elapsed else { return nil }
        if playing, let ts = timestamp { e += max(0, now.timeIntervalSince(ts)) * (rate > 0 ? rate : 1) }
        if let d = duration, d > 0 { e = min(e, d) }
        return max(0, e)
    }

    var sourceAppURL: URL? {
        guard let bundleID else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    var sourceName: String? {
        guard let url = sourceAppURL else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    var sourceIcon: NSImage? {
        guard let url = sourceAppURL else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// Reads now-playing info and controls the player.
///
/// Primary: `/usr/bin/perl mediaremote-adapter.pl MediaRemoteAdapter.framework stream` (bundled,
/// Vendor/mediaremote-adapter). Perl is entitled for MediaRemote, so no permission is needed.
/// The process runs only while someone holds the service (`retain`/`release`), restarts with
/// backoff if it dies, and the service falls back to Spotify / Music distributed notifications
/// (read-only, no controls) when the adapter is missing or fails its startup check.
final class NowPlayingService {
    static let shared = NowPlayingService()

    enum Mode { case starting, adapter, fallback, fixture }
    enum Command: Int {
        case togglePlayPause = 2, next = 4, previous = 5
    }

    private(set) var info: NowPlayingInfo?
    private(set) var mode: Mode = .starting
    var controlsAvailable: Bool { mode == .adapter || mode == .fixture }

    /// Commands are logged instead of run (fixture / --music-test / RIHTIM_MUSIC_DRYRUN=1).
    var dryRun: Bool
    /// Last command line that was run (or would have been, in dry-run).
    private(set) var lastCommandLine: [String] = []

    private var observers: [UUID: () -> Void] = [:]
    private var holders = 0

    // Adapter process
    private var process: Process?
    /// Write end of the wrapper's stdin: closing it (or our death) ends the adapter.
    private var lifeline: Pipe?
    private var stopping = false
    private var failures = 0
    private var startedAt = Date()
    private var restartWork: DispatchWorkItem?
    private var adapterChecked: Bool?
    private let readQueue = DispatchQueue(label: "rihtim.nowplaying.read")
    // Owned by readQueue:
    private var buffer = Data()
    private var state: [String: Any] = [:]
    private var artworkKey = ""
    private var artworkImage: NSImage?
    private var artworkCounter = 0

    // Fallback
    private var fallbackObservers: [NSObjectProtocol] = []

    private init() {
        let env = ProcessInfo.processInfo.environment
        dryRun = env["RIHTIM_MUSIC_DRYRUN"] == "1"
        if let path = env["RIHTIM_MUSIC_FIXTURE"], !path.isEmpty {
            mode = .fixture
            dryRun = true
            loadFixture(path)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopAll()
        }
    }

    // MARK: Observers

    @discardableResult
    func observe(_ block: @escaping () -> Void) -> UUID {
        let id = UUID()
        observers[id] = block
        return id
    }

    func removeObserver(_ id: UUID) { observers[id] = nil }

    private func publish(_ newInfo: NowPlayingInfo?) {
        info = newInfo
        for block in observers.values { block() }
    }

    // MARK: Lifetime

    /// Start listening (counted). Every `retain` needs one `release`.
    func retain() {
        holders += 1
        if holders == 1 { startListening() }
    }

    func release() {
        guard holders > 0 else { return }
        holders -= 1
        if holders == 0 { stopAll() }
    }

    private func startListening() {
        switch mode {
        case .fixture: return
        case .fallback: startFallback(); return
        case .adapter: startProcess(); return
        case .starting: break
        }
        if let ok = adapterChecked {
            ok ? becomeAdapter() : startFallback()
            return
        }
        guard let paths = adapterPaths else {
            NSLog("Rıhtım music: adapter not bundled, using Spotify/Music notifications")
            adapterChecked = false
            startFallback()
            return
        }
        // Startup check off the main thread: the framework loads and `get` answers (null or a dict).
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ok = NowPlayingService.runCheck(paths)
            DispatchQueue.main.async {
                guard let self else { return }
                self.adapterChecked = ok
                if !ok { NSLog("Rıhtım music: adapter check failed, using Spotify/Music notifications") }
                guard self.holders > 0 else { return }
                ok ? self.becomeAdapter() : self.startFallback()
            }
        }
    }

    private func becomeAdapter() {
        mode = .adapter
        startProcess()
        publish(info)
    }

    private func stopAll() {
        restartWork?.cancel()
        restartWork = nil
        stopProcess()
        stopFallback()
    }

    // MARK: Adapter

    private var adapterPaths: (script: String, framework: String)? {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/perl"),
              let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl")?.path,
              let fw = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework").path,
              FileManager.default.fileExists(atPath: fw + "/MediaRemoteAdapter") else { return nil }
        return (script, fw)
    }

    private static func runCheck(_ paths: (script: String, framework: String)) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [paths.script, paths.framework, "get", "--no-artwork"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let deadline = DispatchTime.now() + 5
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        if done.wait(timeout: deadline) == .timedOut { p.terminate(); return false }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard p.terminationStatus == 0 else { return false }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "null" || (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil
    }

    /// Tiny perl parent that runs the adapter and ends it when Rıhtım goes away, even after a crash
    /// or kill -9: it blocks reading our stdin pipe, which hits EOF the moment we die. Exits with the
    /// adapter's status (128+signal if it was killed). No timers, no wakeups.
    private static let lifelineScript = """
    use POSIX ();
    my $pid = fork() // exit 70;
    if ($pid == 0) { open(STDIN, '<', '/dev/null'); exec('/usr/bin/perl', @ARGV) or POSIX::_exit(127); }
    $SIG{TERM} = sub { kill('TERM', $pid) };
    $SIG{CHLD} = sub { if (waitpid($pid, POSIX::WNOHANG()) == $pid) { my $s = $?; exit($s & 127 ? 128 + ($s & 127) : $s >> 8) } };
    while (1) { my $n = sysread(STDIN, my $b, 64); last if defined $n && $n == 0 }
    kill('TERM', $pid); waitpid($pid, 0); exit 0;
    """

    private func startProcess() {
        guard process == nil, let paths = adapterPaths else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", Self.lifelineScript, paths.script, paths.framework, "stream", "--micros", "--debounce=60"]
        let out = Pipe()
        let life = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = life
        readQueue.async { self.buffer.removeAll(); self.state = [:] }
        out.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let chunk = fh.availableData
            guard let self else { return }
            if chunk.isEmpty { fh.readabilityHandler = nil; return }
            self.readQueue.async { self.consume(chunk) }
        }
        p.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus, reason = proc.terminationReason
            DispatchQueue.main.async { self?.processEnded(proc, status: status, reason: reason) }
        }
        stopping = false
        do {
            try p.run()
            process = p
            lifeline = life
            startedAt = Date()
        } catch {
            NSLog("Rıhtım music: could not start adapter: \(error)")
            switchToFallback()
        }
    }

    private func stopProcess() {
        guard let p = process else { return }
        stopping = true
        process = nil
        try? lifeline?.fileHandleForWriting.close()
        lifeline = nil
        if p.isRunning { p.terminate() }
    }

    private func processEnded(_ p: Process, status: Int32, reason: Process.TerminationReason) {
        if let current = process, current !== p { return }
        process = nil
        try? lifeline?.fileHandleForWriting.close()
        lifeline = nil
        if stopping || holders == 0 { stopping = false; return }
        if Date().timeIntervalSince(startedAt) > 60 { failures = 0 }
        failures += 1
        // Per the adapter docs a non-zero exit is fatal: don't loop on it. 128+ = killed by a signal
        // (see lifelineScript): worth a restart.
        if reason == .exit && status != 0 && status < 128 && failures >= 2 {
            NSLog("Rıhtım music: adapter exits with \(status), using Spotify/Music notifications")
            switchToFallback()
            return
        }
        let delays: [Double] = [1, 2, 5, 10, 30, 60]
        let delay = delays[min(failures - 1, delays.count - 1)]
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.holders > 0, self.mode == .adapter else { return }
            self.startProcess()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func switchToFallback() {
        stopProcess()
        adapterChecked = false
        startFallback()
    }

    /// readQueue: split stdout into JSON lines.
    private func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            handleLine(line)
        }
    }

    /// readQueue: merge one stream message into `state` and publish a snapshot.
    private func handleLine(_ line: Data) {
        guard !line.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = obj["payload"] as? [String: Any] else { return }
        if (obj["diff"] as? Bool) == true {
            for (k, v) in payload {
                if v is NSNull { state[k] = nil } else { state[k] = v }
            }
        } else {
            state = payload
        }
        let snapshot = makeInfo(state)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.mode == .adapter, self.process != nil else { return }
            self.publish(snapshot)
        }
    }

    /// Builds an info from an adapter dictionary (`get` / `stream` payload, with or without --micros).
    /// Decodes artwork once per distinct image.
    private func makeInfo(_ d: [String: Any]) -> NowPlayingInfo? {
        guard let title = d["title"] as? String, !title.isEmpty else { return nil }
        func num(_ k: String) -> Double? { (d[k] as? NSNumber)?.doubleValue }
        var info = NowPlayingInfo(title: title)
        info.artist = d["artist"] as? String ?? ""
        info.album = d["album"] as? String ?? ""
        info.playing = (d["playing"] as? Bool) ?? false
        info.duration = num("durationMicros").map { $0 / 1_000_000 } ?? num("duration")
        info.elapsed = num("elapsedTimeMicros").map { $0 / 1_000_000 } ?? num("elapsedTime")
        if let ts = num("timestampEpochMicros") {
            info.timestamp = Date(timeIntervalSince1970: ts / 1_000_000)
        } else if let s = d["timestamp"] as? String {
            info.timestamp = ISO8601DateFormatter().date(from: s)
        }
        if let r = num("playbackRate"), r > 0 { info.rate = r }
        info.bundleID = (d["parentApplicationBundleIdentifier"] as? String) ?? (d["bundleIdentifier"] as? String)
        if let b64 = d["artworkData"] as? String, !b64.isEmpty {
            // Cheap identity: length + both ends of the string.
            let key = "\(b64.count):\(b64.prefix(64)):\(b64.suffix(64))"
            if key != artworkKey {
                artworkKey = key
                artworkImage = Data(base64Encoded: b64, options: .ignoreUnknownCharacters).flatMap { NSImage(data: $0) }
                artworkCounter += 1
            }
        } else {
            if !artworkKey.isEmpty { artworkCounter += 1 }
            artworkKey = ""
            artworkImage = nil
        }
        info.artwork = artworkImage
        info.artworkID = artworkCounter
        return info
    }

    // MARK: Controls

    /// The command line for a control (also what dry-run logs).
    func commandLine(for command: Command) -> [String]? {
        guard let paths = adapterPaths else {
            return mode == .fixture ? ["/usr/bin/perl", "mediaremote-adapter.pl", "MediaRemoteAdapter.framework", "send", "\(command.rawValue)"] : nil
        }
        return ["/usr/bin/perl", paths.script, paths.framework, "send", "\(command.rawValue)"]
    }

    func send(_ command: Command) {
        // Nothing playing → nothing to control (a toggle could otherwise start some app's playback).
        guard controlsAvailable, info != nil, let cmd = commandLine(for: command) else { return }
        lastCommandLine = cmd
        // Optimistic play/pause so the UI answers immediately; the stream confirms a moment later.
        if command == .togglePlayPause, var i = info {
            let now = Date()
            i.elapsed = i.elapsed(at: now)
            i.timestamp = now
            i.playing.toggle()
            publish(i)
        }
        if dryRun {
            NSLog("Rıhtım music dry-run: %@", cmd.joined(separator: " "))
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cmd[0])
        p.arguments = Array(cmd.dropFirst())
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        // If the player ignored the command the stream stays silent: drop the optimistic state.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.mode == .adapter, self.process != nil else { return }
            let snapshot = self.readQueue.sync { self.makeInfo(self.state) }
            if snapshot?.playing != self.info?.playing { self.publish(snapshot) }
        }
    }

    /// Brings the playing app to the front (never starts playback).
    func openSource() {
        guard let url = info?.sourceAppURL else { return }
        if dryRun {
            NSLog("Rıhtım music dry-run: open %@", url.path)
            lastCommandLine = ["open", url.path]
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Fallback (read-only)

    private func startFallback() {
        mode = .fallback
        guard fallbackObservers.isEmpty else { return }
        let dnc = DistributedNotificationCenter.default()
        let sources: [(String, String)] = [("com.spotify.client.PlaybackStateChanged", "com.spotify.client"),
                                           ("com.apple.Music.playerInfo", "com.apple.Music")]
        for (name, bundle) in sources {
            let o = dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] n in
                self?.handleFallback(n.userInfo ?? [:], bundleID: bundle)
            }
            fallbackObservers.append(o)
        }
        publish(info)
    }

    private func stopFallback() {
        let dnc = DistributedNotificationCenter.default()
        for o in fallbackObservers { dnc.removeObserver(o) }
        fallbackObservers = []
    }

    private func handleFallback(_ u: [AnyHashable: Any], bundleID: String) {
        let state = u["Player State"] as? String ?? ""
        guard state != "Stopped", let title = u["Name"] as? String, !title.isEmpty else {
            if info?.bundleID == bundleID || state == "Stopped" { publish(nil) }
            return
        }
        var i = NowPlayingInfo(title: title)
        i.artist = u["Artist"] as? String ?? ""
        i.album = u["Album"] as? String ?? ""
        i.playing = state == "Playing"
        i.bundleID = bundleID
        // Spotify: "Duration" ms, Music: "Total Time" ms. Position in seconds (Spotify only).
        if let ms = (u["Duration"] as? NSNumber) ?? (u["Total Time"] as? NSNumber) { i.duration = ms.doubleValue / 1000 }
        if let pos = u["Playback Position"] as? NSNumber {
            i.elapsed = pos.doubleValue
            i.timestamp = Date()
        }
        publish(i)
    }

    // MARK: Fixture

    private func loadFixture(_ path: String) {
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            NSLog("Rıhtım music: fixture unreadable: \(path)")
            return
        }
        // A `get` payload, or a stream line ({"payload": {...}}).
        var dict = (obj as? [String: Any]).map { ($0["payload"] as? [String: Any]) ?? $0 } ?? [:]
        // Make progress move from "now".
        if dict["timestampEpochMicros"] != nil || dict["timestamp"] != nil {
            dict["timestampEpochMicros"] = Date().timeIntervalSince1970 * 1_000_000
            dict["timestamp"] = nil
        }
        info = readQueue.sync { makeInfo(dict) }
    }

    /// Debug window: replace the current info (fixture mode only).
    func setFixture(_ newInfo: NowPlayingInfo?) {
        guard mode == .fixture else { return }
        publish(newInfo)
    }
}
