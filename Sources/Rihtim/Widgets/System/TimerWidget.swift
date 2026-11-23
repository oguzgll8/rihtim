import AppKit

/// Pomodoro: focus → break cycle with a ring countdown. Keeps the end date (not a counting timer),
/// so it survives the dock hiding, rebuilds and relaunches. Only a one-shot timer at the end date
/// runs while the dock is hidden; the 1 s display tick runs only while visible.
final class TimerWidget: SystemWidget {
    enum Phase: String, Codable { case work, rest }

    struct State: Codable {
        var phase: Phase = .work
        var endDate: Date?          // running
        var remaining: Double?      // paused (seconds left)
        var workMinutes: Double?    // preset chosen from the menu (overrides the option)
        var total: Double?          // length of the current run, for the ring
        var optionMinutes: String?  // option value the preset was chosen against
    }

    private let gauge = GaugeCanvas()
    private var state = State()
    private lazy var ticker = AlignedTicker(interval: 1) { [weak self] in self?.render(animated: true) }
    private var finishTimer: Timer?
    private let stateURL: URL

    init(item: DockItem) {
        stateURL = WidgetCache.directory("widget-state").appendingPathComponent("timer-\(item.id.uuidString).json")
        super.init(item: item, canvas: gauge)
        if let s = WidgetCache.read(State.self, stateURL) { state = s }
        // A preset chosen against an older option value no longer applies.
        if state.optionMinutes != option("minutes") { state.workMinutes = nil }
        // Ended while we were not running: settle silently.
        if let end = state.endDate, end <= Date() { finishPhase(silently: true) }
        scheduleFinish()
        render(animated: false)
    }

    // MARK: Model

    private var workLength: Double {
        if let m = state.workMinutes { return m * 60 }
        return (Double(option("minutes")?.replacingOccurrences(of: ",", with: ".") ?? "") ?? 25).clamped(1, 600) * 60
    }

    private var breakLength: Double {
        (Double(option("break")?.replacingOccurrences(of: ",", with: ".") ?? "") ?? 5).clamped(1, 120) * 60
    }

    private var phaseLength: Double { state.phase == .work ? workLength : breakLength }

    var isRunning: Bool { state.endDate != nil }
    var isPaused: Bool { state.remaining != nil }

    private var remaining: Double {
        if let end = state.endDate { return max(0, end.timeIntervalSinceNow) }
        if let r = state.remaining { return r }
        return phaseLength
    }

    private func save() {
        state.optionMinutes = option("minutes")
        WidgetCache.write(state, stateURL)
    }

    // MARK: Actions

    func start() {
        let left = state.remaining ?? phaseLength
        if state.remaining == nil { state.total = phaseLength }
        state.endDate = Date().addingTimeInterval(left)
        state.remaining = nil
        changed()
    }

    func pause() {
        guard let end = state.endDate else { return }
        state.remaining = max(0, end.timeIntervalSinceNow)
        state.endDate = nil
        changed()
    }

    func reset() {
        state.phase = .work
        state.endDate = nil
        state.remaining = nil
        state.total = nil
        changed()
    }

    func startBreak() {
        state.phase = .rest
        state.remaining = nil
        state.total = breakLength
        state.endDate = Date().addingTimeInterval(breakLength)
        changed()
    }

    private func choose(minutes: Double) {
        state.workMinutes = minutes
        state.phase = .work
        state.remaining = nil
        state.total = minutes * 60
        state.endDate = Date().addingTimeInterval(minutes * 60)
        changed()
    }

    private func changed() {
        save()
        scheduleFinish()
        updateTicker()
        render(animated: true)
    }

    private func scheduleFinish() {
        finishTimer?.invalidate()
        finishTimer = nil
        guard let end = state.endDate else { return }
        let t = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in self?.finishPhase(silently: false) }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        finishTimer = t
    }

    /// Focus ends → chime and the break starts. Break ends → chime and focus waits for a click.
    private func finishPhase(silently: Bool) {
        let wasWork = state.phase == .work
        if !silently {
            NSSound(named: "Glass")?.play()
            gauge.pulse(color: wasWork ? .systemGreen : TimerWidget.focusColor)
        }
        if wasWork && !silently {
            state.phase = .rest
            state.total = breakLength
            state.endDate = Date().addingTimeInterval(breakLength)
            state.remaining = nil
        } else {
            state.phase = .work
            state.endDate = nil
            state.remaining = nil
            state.total = nil
        }
        save()
        scheduleFinish()
        updateTicker()
        render(animated: true)
    }

    // MARK: Display

    static let focusColor = NSColor(srgbRed: 1, green: 0.36, blue: 0.27, alpha: 1)
    static let restColor = NSColor(srgbRed: 0.20, green: 0.78, blue: 0.55, alpha: 1)

    private func updateTicker() {
        if isActive && isRunning { if !ticker.isRunning { ticker.start() } } else { ticker.stop() }
    }

    private func render(animated: Bool) {
        let left = remaining
        let total = max(1, state.total ?? phaseLength)
        gauge.ringColor = state.phase == .work ? TimerWidget.focusColor : TimerWidget.restColor
        gauge.dimmed = isPaused
        gauge.set(value: (isRunning || isPaused) ? CGFloat(left / total) : 1, animated: animated)

        let idle = !isRunning && !isPaused
        if idle {
            let mins = Int((phaseLength / 60).rounded())
            gauge.parts = [.symbol("play.fill", scale: 0.55, color: TimerWidget.focusColor), .text("\(mins)", scale: 1)]
            gauge.caption = L("DK", "MIN")
            gauge.compactParts = nil
        } else {
            gauge.parts = [.text(WidgetFormat.duration(left), scale: 1)]
            gauge.compactParts = left >= 60
                ? [.text("\(Int((left / 60).rounded(.up)))", scale: 1), .text(L("dk", "m"), scale: 0.5)]
                : [.text("\(Int(left.rounded(.up)))", scale: 1), .text(L("sn", "s"), scale: 0.5)]
            gauge.caption = isPaused ? L("DURDU", "PAUSED") : (state.phase == .work ? L("ODAK", "FOCUS") : L("MOLA", "BREAK"))
        }
        gauge.mainScale = idle ? 1 : 0.9
        let phase = state.phase == .work ? L("Odak", "Focus") : L("Mola", "Break")
        if idle {
            setLabel(L("Pomodoro", "Pomodoro"))
        } else {
            setLabel("\(phase) \(WidgetFormat.duration(left))" + (isPaused ? " ⏸" : ""))
        }
    }

    // MARK: DockWidget

    override func click(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        if isRunning { pause() } else { start() }
    }

    override func menuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if isRunning {
            items.append(menuItem(L("Duraklat", "Pause"), symbol: "pause.fill") { [weak self] in self?.pause() })
        } else {
            items.append(menuItem(isPaused ? L("Devam et", "Resume") : L("Başlat", "Start"), symbol: "play.fill") { [weak self] in self?.start() })
        }
        let current = Int((workLength / 60).rounded())
        for m in [5, 15, 25, 50] {
            items.append(menuItem(L("\(m) dakika", "\(m) minutes"), checked: m == current) { [weak self] in self?.choose(minutes: Double(m)) })
        }
        items.append(menuItem(L("Mola modu", "Break Mode"), symbol: "cup.and.saucer.fill", checked: state.phase == .rest) { [weak self] in
            self?.startBreak()
        })
        items.append(menuItem(L("Sıfırla", "Reset"), symbol: "arrow.counterclockwise") { [weak self] in self?.reset() })
        items.append(.separator())
        return items
    }

    override func activeChanged(_ active: Bool) {
        updateTicker()
        if active { render(animated: false) }
    }

    override func specChanged(from old: WidgetSpec) {
        if old.options["minutes"] != spec.options["minutes"] { state.workMinutes = nil; save() }
        render(animated: true)
    }

    override func teardown() {
        ticker.stop()
        finishTimer?.invalidate()
        finishTimer = nil
        super.teardown()
    }
}

extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(hi, Swift.max(lo, self)) }
}
