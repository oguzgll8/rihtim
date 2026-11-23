import AppKit
import SwiftUI

// MARK: - Clock

/// Analog face like the Clock app icon. Ticks once a minute (or second with "seconds"="1"),
/// only while the dock is on screen.
final class ClockWidget: SystemWidget {
    private let face = ClockFaceCanvas()
    private lazy var ticker = AlignedTicker(interval: showSeconds ? 1 : 60) { [weak self] in self?.tick(animated: true) }
    private var observers: [NSObjectProtocol] = []

    private var showSeconds: Bool { option("seconds") == "1" }
    private var use24h: Bool { option("24h") != "0" }

    init(item: DockItem) {
        super.init(item: item, canvas: face)
        face.showsSeconds = showSeconds
        tick(animated: false)
        let nc = NotificationCenter.default
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.resync() })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                                          queue: .main) { [weak self] _ in self?.resync() })
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) } }

    private func resync() {
        tick(animated: false)
        if isActive { ticker.start() }
    }

    private func tick(animated: Bool) {
        let now = Date()
        face.set(date: now, animated: animated && isActive)
        setLabel(WidgetFormat.time(now, twentyFour: use24h))
    }

    override func activeChanged(_ active: Bool) {
        if active {
            tick(animated: false)
            ticker.start()
        } else {
            ticker.stop()
        }
    }

    override func specChanged(from old: WidgetSpec) {
        ticker.stop()
        ticker = AlignedTicker(interval: showSeconds ? 1 : 60) { [weak self] in self?.tick(animated: true) }
        face.showsSeconds = showSeconds
        tick(animated: false)
        if isActive { ticker.start() }
    }

    override func click(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        let clock = URL(fileURLWithPath: "/System/Applications/Clock.app")
        if FileManager.default.fileExists(atPath: clock.path) {
            NSWorkspace.shared.openApplication(at: clock, configuration: NSWorkspace.OpenConfiguration())
        } else if let u = URL(string: "x-apple.systempreferences:com.apple.Date-Time-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
    }

    override func teardown() {
        ticker.stop()
        super.teardown()
    }
}

final class ClockFaceCanvas: WidgetCanvas {
    private let hourHand = CAShapeLayer()
    private let minuteHand = CAShapeLayer()
    private let secondHand = CAShapeLayer()
    private var angles: (h: CGFloat, m: CGFloat, s: CGFloat) = (0, 0, 0)

    var showsSeconds = false { didSet { secondHand.isHidden = !showsSeconds } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for l in [hourHand, minuteHand, secondHand] {
            l.actions = ["transform": NSNull(), "path": NSNull(), "bounds": NSNull(), "position": NSNull(), "fillColor": NSNull()]
            l.shadowOpacity = 0.25
            l.shadowOffset = CGSize(width: 0, height: -0.5)
            l.shadowRadius = 0.6
            l.shadowColor = NSColor.black.cgColor
            layer?.addSublayer(l)
        }
        secondHand.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var faceRect: NSRect {
        let t = tileRect
        return t.insetBy(dx: t.width * 0.075, dy: t.width * 0.075)
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = tileRect
        let dark = isDark
        // Body: graphite like the Clock app icon.
        WidgetDraw.drawTile(t, top: NSColor(white: dark ? 0.22 : 0.17, alpha: 1), bottom: NSColor(white: dark ? 0.10 : 0.04, alpha: 1),
                            hairline: dark ? NSColor(white: 1, alpha: 0.12) : nil)

        let f = faceRect
        let facePath = NSBezierPath(ovalIn: f)
        let faceTop = dark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 1, alpha: 1)
        let faceBottom = dark ? NSColor(white: 0.11, alpha: 1) : NSColor(white: 0.93, alpha: 1)
        NSGradient(starting: faceTop, ending: faceBottom)?.draw(in: facePath, angle: -90)

        let ink = dark ? NSColor(white: 0.96, alpha: 1) : NSColor(white: 0.08, alpha: 1)
        let R = f.width / 2
        let c = NSPoint(x: f.midX, y: f.midY)

        // Minute ticks on bigger faces, hour ticks always.
        if R >= 24 {
            ink.withAlphaComponent(0.35).setStroke()
            for i in 0..<60 where i % 5 != 0 {
                let a = CGFloat(i) / 60 * 2 * .pi
                let p = NSBezierPath()
                p.move(to: NSPoint(x: c.x + sin(a) * R * 0.86, y: c.y + cos(a) * R * 0.86))
                p.line(to: NSPoint(x: c.x + sin(a) * R * 0.93, y: c.y + cos(a) * R * 0.93))
                p.lineWidth = max(0.5, R * 0.012)
                p.stroke()
            }
        }
        let numerals = R >= 22
        for i in 0..<12 {
            let a = CGFloat(i) / 12 * 2 * .pi
            if numerals {
                let n = i == 0 ? "12" : "\(i)"
                let font = NSFont.systemFont(ofSize: R * 0.25, weight: .medium)
                WidgetDraw.text(n, font: font, color: ink, cx: c.x + sin(a) * R * 0.70, cy: c.y + cos(a) * R * 0.70)
            } else {
                let p = NSBezierPath()
                let inner: CGFloat = i % 3 == 0 ? 0.70 : 0.78
                p.move(to: NSPoint(x: c.x + sin(a) * R * inner, y: c.y + cos(a) * R * inner))
                p.line(to: NSPoint(x: c.x + sin(a) * R * 0.90, y: c.y + cos(a) * R * 0.90))
                p.lineWidth = max(1, R * (i % 3 == 0 ? 0.09 : 0.06))
                p.lineCapStyle = .round
                ink.withAlphaComponent(i % 3 == 0 ? 0.9 : 0.55).setStroke()
                p.stroke()
            }
        }
    }

    override func layoutLayers() {
        let f = faceRect
        let R = f.width / 2
        let c = CGPoint(x: f.midX, y: f.midY)
        func hand(len: CGFloat, width: CGFloat, tail: CGFloat, cap: CGFloat) -> CGPath {
            let p = CGMutablePath()
            p.addRoundedRect(in: CGRect(x: c.x - width / 2, y: c.y - tail, width: width, height: len + tail),
                             cornerWidth: width / 2, cornerHeight: width / 2)
            if cap > 0 { p.addEllipse(in: CGRect(x: c.x - cap, y: c.y - cap, width: cap * 2, height: cap * 2)) }
            return p
        }
        let hourW = max(1.6, R * 0.085), minW = max(1.2, R * 0.06)
        hourHand.path = hand(len: R * 0.52, width: hourW, tail: R * 0.08, cap: 0)
        minuteHand.path = hand(len: R * 0.78, width: minW, tail: R * 0.08, cap: max(1.5, R * 0.075))
        secondHand.path = hand(len: R * 0.86, width: max(0.7, R * 0.022), tail: R * 0.2, cap: max(1.2, R * 0.055))
        for l in [hourHand, minuteHand, secondHand] {
            l.bounds = bounds
            l.position = CGPoint(x: bounds.midX, y: bounds.midY)
            l.shadowPath = l.path
            l.contentsScale = window?.backingScaleFactor ?? 2
        }
        apply(animated: false)
    }

    override func updateLayerColors() {
        let ink = isDark ? NSColor(white: 0.96, alpha: 1) : NSColor(white: 0.08, alpha: 1)
        hourHand.fillColor = ink.cgColor
        minuteHand.fillColor = ink.cgColor
        secondHand.fillColor = NSColor(srgbRed: 1, green: 0.58, blue: 0, alpha: 1).cgColor
    }

    func set(date: Date, animated: Bool) {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute, .second], from: date)
        let h = CGFloat(comps.hour ?? 0), m = CGFloat(comps.minute ?? 0), s = CGFloat(comps.second ?? 0)
        let secs = showsSeconds ? s : 0
        angles = (h: ((h.truncatingRemainder(dividingBy: 12)) + m / 60 + secs / 3600) / 12 * 2 * .pi,
                  m: (m + secs / 60) / 60 * 2 * .pi,
                  s: s / 60 * 2 * .pi)
        apply(animated: animated)
    }

    /// Last rotation set per hand (radians, clockwise = negative), to animate forward across 12.
    private var shown: [CGFloat] = [0, 0, 0]

    private func apply(animated: Bool) {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let twoPi = 2 * CGFloat.pi
        for (i, (l, a)) in [(hourHand, angles.h), (minuteHand, angles.m), (secondHand, angles.s)].enumerated() {
            let last = shown[i]
            var target = -a
            while target > last + 0.0001 { target -= twoPi }
            while target <= last - twoPi { target += twoPi }
            let delta = target - last
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l.transform = CATransform3DMakeRotation(target, 0, 0, 1)
            CATransaction.commit()
            shown[i] = target.truncatingRemainder(dividingBy: twoPi)
            // Small forward steps get a springy tick; big jumps (resync) just snap.
            guard animated, !reduce, abs(delta) > 0.0001, delta > -.pi / 2 else { continue }
            let spring = CASpringAnimation(keyPath: "transform.rotation.z")
            spring.fromValue = last
            spring.toValue = target
            spring.damping = 14
            spring.stiffness = 420
            spring.mass = 0.6
            spring.duration = min(0.6, spring.settlingDuration)
            l.add(spring, forKey: "tick")
        }
    }
}

// MARK: - Date

/// Live calendar icon: red weekday strip + big day number. Changes at midnight.
final class DateWidget: SystemWidget {
    private let tile = DateTileCanvas()
    private var observers: [NSObjectProtocol] = []

    init(item: DockItem) {
        super.init(item: item, canvas: tile)
        refresh()
        // Day changes come as notifications: no timer needed, even while visible.
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    private func refresh() {
        let now = Date()
        tile.date = now
        setLabel(WidgetFormat.string(now, template: "dMMMM"))
    }

    override func activeChanged(_ active: Bool) {
        if active { refresh() }
    }

    override func makeDetailView() -> NSView? { widgetDetail(MonthCalendarView()) }
}

final class DateTileCanvas: WidgetCanvas {
    var date = Date() { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        DateTileCanvas.drawCalendarTile(tileRect, date: date, dark: isDark, body: .day)
    }

    enum Body { case day, none }

    /// Shared with the calendar widget. Returns the body rect below the strip.
    @discardableResult
    static func drawCalendarTile(_ t: NSRect, date: Date, dark: Bool, body: Body, stripText: String? = nil) -> NSRect {
        let path = WidgetDraw.drawTile(t, top: dark ? NSColor(white: 0.20, alpha: 1) : .white,
                                       bottom: dark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.95, alpha: 1),
                                       hairline: dark ? NSColor(white: 1, alpha: 0.1) : NSColor(white: 0, alpha: 0.05))
        let stripH = (t.height * 0.27).rounded()
        let strip = NSRect(x: t.minX, y: t.maxY - stripH, width: t.width, height: stripH)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(starting: NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1),
                   ending: NSColor(srgbRed: 0.90, green: 0.16, blue: 0.14, alpha: 1))?.draw(in: strip, angle: -90)
        NSGraphicsContext.restoreGraphicsState()

        let weekday = stripText ?? WidgetFormat.string(date, template: "EEE").uppercased(with: WidgetFormat.locale)
            .replacingOccurrences(of: ".", with: "")
        let wf = WidgetDraw.fitting(weekday, width: t.width * 0.8, max: stripH * 0.62, weight: .bold)
        WidgetDraw.text(weekday, font: wf, color: .white, cx: t.midX, cy: strip.midY, kern: stripH * 0.03)

        let bodyRect = NSRect(x: t.minX, y: t.minY, width: t.width, height: t.height - stripH)
        if body == .day {
            let day = "\(Calendar.current.component(.day, from: date))"
            let font = NSFont.systemFont(ofSize: bodyRect.height * 0.66, weight: .light)
            let ink = dark ? NSColor(white: 0.96, alpha: 1) : NSColor(white: 0.1, alpha: 1)
            WidgetDraw.text(day, font: font, color: ink, cx: t.midX, cy: bodyRect.midY + bodyRect.height * 0.02, kern: -bodyRect.height * 0.02)
        }
        return bodyRect
    }
}

/// Month grid for the date widget's panel.
struct MonthCalendarView: View {
    @State private var offset = 0
    private let today = Date()

    private var cal: Calendar {
        var c = Calendar.current
        c.locale = WidgetFormat.locale
        return c
    }

    private var month: Date {
        let start = cal.date(from: cal.dateComponents([.year, .month], from: today)) ?? today
        return cal.date(byAdding: .month, value: offset, to: start) ?? start
    }

    private var days: [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        let first = cal.component(.weekday, from: month)
        let lead = (first - cal.firstWeekday + 7) % 7
        var out: [Date?] = Array(repeating: nil, count: lead)
        for d in range { out.append(cal.date(byAdding: .day, value: d - 1, to: month)) }
        while out.count % 7 != 0 { out.append(nil) }
        return out
    }

    private var weekdaySymbols: [String] {
        let s = cal.veryShortStandaloneWeekdaySymbols
        let i = cal.firstWeekday - 1
        return Array(s[i...] + s[..<i])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(WidgetFormat.string(today, template: "EEEEdMMMM"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .systemRed))
                    Text(WidgetFormat.string(month, template: "MMMMyyyy").capitalized(with: WidgetFormat.locale))
                        .font(.system(size: 17, weight: .bold))
                        .contentTransition(.numericText())
                }
                Spacer()
                HStack(spacing: 2) {
                    navButton("chevron.left") { offset -= 1 }
                    Button { withAnimation(.snappy) { offset = 0 } } label: {
                        Circle().fill(Color(nsColor: .systemRed)).frame(width: 7, height: 7).frame(width: 20, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help(L("Bugün", "Today"))
                    navButton("chevron.right") { offset += 1 }
                }
            }
            let cols = Array(repeating: GridItem(.fixed(28), spacing: 2), count: 7)
            LazyVGrid(columns: cols, spacing: 2) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).frame(height: 16)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                    if let d {
                        let isToday = cal.isDate(d, inSameDayAs: today)
                        let wd = cal.component(.weekday, from: d)
                        Text("\(cal.component(.day, from: d))")
                            .font(.system(size: 12, weight: isToday ? .bold : .regular).monospacedDigit())
                            .foregroundStyle(isToday ? Color.white : (wd == 1 || wd == 7 ? Color.secondary : Color.primary))
                            .frame(width: 26, height: 24)
                            .background {
                                if isToday { Circle().fill(Color(nsColor: .systemRed)).frame(width: 24, height: 24) }
                            }
                    } else {
                        Color.clear.frame(width: 26, height: 24)
                    }
                }
            }
            .id(offset)
            .transition(.opacity)
        }
        .padding(14)
        .frame(width: 236)
    }

    private func navButton(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}
