import AppKit
import EventKit
import SwiftUI

/// Next event (today/tomorrow) with a join button for Zoom / Meet / Teams links. Calendar access is
/// requested ONLY when the user clicks "Takvime izin ver" in the widget's panel — never at launch.
final class CalendarWidget: SystemWidget {
    struct Event: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let color: NSColor
        let calendar: String
        let location: String?
        let joinURL: URL?
    }

    enum Access { case notDetermined, denied, granted }

    final class Model: ObservableObject {
        @Published var access: Access = .notDetermined
        @Published var events: [Event] = []
        @Published var now = Date()
    }

    private let tile = CalendarTileCanvas()
    let model = Model()
    private var store: EKEventStore?
    private var storeObserver: NSObjectProtocol?
    private lazy var ticker = AlignedTicker(interval: 60) { [weak self] in self?.reload() }
    /// Gallery/test previews: "denied" (not-authorized state) or "sample" (fake events). Never touches EventKit.
    private let preview: String?

    init(item: DockItem) {
        preview = item.widget?.options["preview"]
        super.init(item: item, canvas: tile)
        reload()
    }

    deinit { if let storeObserver { NotificationCenter.default.removeObserver(storeObserver) } }

    private static var systemAccess: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .granted
        case .notDetermined, .writeOnly: return .notDetermined
        default: return .denied
        }
    }

    private var access: Access {
        if preview == "sample" { return .granted }
        if preview != nil { return .notDetermined }
        return CalendarWidget.systemAccess
    }

    /// Creates the store only once access is granted (creating it never prompts, but there is no
    /// reason to touch EventKit before that).
    private func ensureStore() -> EKEventStore? {
        if let store { return store }
        guard preview == nil, CalendarWidget.systemAccess == .granted else { return nil }
        let s = EKEventStore()
        store = s
        storeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: s, queue: .main) { [weak self] _ in
            self?.reload()
        }
        return s
    }

    func reload() {
        let now = Date()
        model.now = now
        let a = access
        model.access = a
        if a == .granted {
            model.events = preview == "sample" ? CalendarWidget.sampleEvents(now) : fetchEvents(now)
        } else {
            model.events = []
        }
        let next = model.events.first(where: { !$0.allDay && $0.end > now }) ?? model.events.first
        tile.state = a != .granted ? .locked : (next.map { .event($0, now: now) } ?? .free)
        setLabel(CalendarWidget.label(for: next, access: a, now: now))
    }

    private func fetchEvents(_ now: Date) -> [Event] {
        guard let store = ensureStore() else { return [] }
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(172_800)
        let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-6 * 3600), end: end, calendars: nil)
        return store.events(matching: pred)
            .filter { $0.endDate > now && $0.status != .canceled }
            .sorted { ($0.isAllDay ? 1 : 0, $0.startDate) < ($1.isAllDay ? 1 : 0, $1.startDate) }
            .prefix(8)
            .map { e in
                Event(id: e.eventIdentifier ?? UUID().uuidString, title: e.title?.isEmpty == false ? e.title! : L("Adsız etkinlik", "Untitled event"),
                      start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                      color: e.calendar?.color ?? .systemRed, calendar: e.calendar?.title ?? "",
                      location: e.location?.isEmpty == false ? e.location : nil,
                      joinURL: CalendarWidget.meetingLink(url: e.url, location: e.location, notes: e.notes))
            }
    }

    static func label(for e: Event?, access: Access, now: Date) -> String {
        guard access == .granted else { return L("Takvim izni", "Calendar access") }
        guard let e else { return L("Takvim boş", "Nothing next") }
        if e.allDay { return e.title }
        if e.start <= now { return L("Şimdi · ", "Now · ") + e.title }
        let mins = Int(ceil(e.start.timeIntervalSince(now) / 60))
        if mins <= 60 { return L("\(mins) dk sonra", "in \(mins) min") }
        let time = WidgetFormat.time(e.start)
        if !Calendar.current.isDateInToday(e.start) { return L("Yarın ", "Tomorrow ") + time }
        return "\(time) · \(e.title)"
    }

    /// Zoom, Google Meet, Teams (and Webex) links in the URL, location or notes.
    static func meetingLink(url: URL?, location: String?, notes: String?) -> URL? {
        let pattern = "https?://(?:[a-z0-9-]+\\.)*(?:zoom\\.us/(?:j|my|s|w)/[^\\s<>\"']+|meet\\.google\\.com/[a-z0-9-]+|teams\\.microsoft\\.com/l/meetup-join/[^\\s<>\"']+|teams\\.live\\.com/meet/[^\\s<>\"']+|[a-z0-9-]+\\.webex\\.com/[^\\s<>\"']+)"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        for text in [url?.absoluteString, location, notes].compactMap({ $0 }) {
            let ns = text as NSString
            if let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                var s = ns.substring(with: m.range)
                while let last = s.last, ").,;>".contains(last) { s.removeLast() }
                if let u = URL(string: s) { return u }
            }
        }
        return nil
    }

    static func sampleEvents(_ now: Date) -> [Event] {
        let cal = Calendar.current
        let soon = cal.date(bySetting: .second, value: 0, of: now.addingTimeInterval(20 * 60)) ?? now
        return [
            Event(id: "a", title: L("Haftalık ekip toplantısı", "Weekly team sync"), start: soon, end: soon.addingTimeInterval(1800),
                  allDay: false, color: .systemBlue, calendar: L("İş", "Work"), location: "Google Meet",
                  joinURL: URL(string: "https://meet.google.com/abc-defg-hij")),
            Event(id: "b", title: L("Öğle yemeği", "Lunch"), start: soon.addingTimeInterval(7200), end: soon.addingTimeInterval(10800),
                  allDay: false, color: .systemOrange, calendar: L("Kişisel", "Personal"), location: "Karaköy", joinURL: nil),
        ]
    }

    // MARK: Access

    func requestAccess() {
        guard preview == nil else { return }
        let s = EKEventStore()
        s.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.store = nil
                self?.reload()
                if let self, self.isActive, !self.ticker.isRunning { self.ticker.start() }
            }
        }
    }

    static func openPrivacySettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(u) }
    }

    // MARK: DockWidget

    override func activeChanged(_ active: Bool) {
        if active {
            reload()
            ticker.start()
        } else {
            ticker.stop()
        }
    }

    override func teardown() {
        ticker.stop()
        super.teardown()
    }

    override func click(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        reload()
        super.click(anchor: anchor, edge: edge, screen: screen)
    }

    override func makeDetailView() -> NSView? {
        widgetDetail(CalendarDetailView(model: model, onRequest: { [weak self] in self?.requestAccess() }))
    }
}

final class CalendarTileCanvas: WidgetCanvas {
    enum State { case locked, free, event(CalendarWidget.Event, now: Date) }
    var state: State = .free { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let t = tileRect
        let dark = isDark
        let ink = dark ? NSColor(white: 0.96, alpha: 1) : NSColor(white: 0.1, alpha: 1)
        let secondary = dark ? NSColor(white: 1, alpha: 0.55) : NSColor(white: 0, alpha: 0.45)
        switch state {
        case .locked:
            let body = DateTileCanvas.drawCalendarTile(t, date: Date(), dark: dark, body: .none)
            WidgetDraw.drawSymbol(WidgetDraw.symbol("lock.fill", pointSize: 64, weight: .semibold, color: secondary),
                                  cx: t.midX, cy: body.midY + body.height * 0.02, h: body.height * 0.42)
        case .free:
            let body = DateTileCanvas.drawCalendarTile(t, date: Date(), dark: dark, body: .none)
            WidgetDraw.drawSymbol(WidgetDraw.symbol("checkmark", pointSize: 64, weight: .bold, color: .systemGreen),
                                  cx: t.midX, cy: body.midY + body.height * 0.02, h: body.height * 0.38)
        case let .event(e, now):
            let cal = Calendar.current
            let strip: String = {
                if !cal.isDateInToday(e.start) && e.start > now { return L("YARIN", "TMRW") }
                return WidgetFormat.string(e.start, template: "EEE").uppercased(with: WidgetFormat.locale).replacingOccurrences(of: ".", with: "")
                    + " \(cal.component(.day, from: e.start))"
            }()
            let body = DateTileCanvas.drawCalendarTile(t, date: e.start, dark: dark, body: .none, stripText: strip)
            let ongoing = e.start <= now
            let text = e.allDay ? L("Tüm gün", "All day") : (ongoing ? L("Şimdi", "Now") : WidgetFormat.time(e.start))
            let dot = max(3, t.width * 0.11)
            let gap = t.width * 0.05
            let f = WidgetDraw.fitting(text, width: t.width * 0.86 - dot - gap, max: body.height * 0.42, weight: .bold, mono: true)
            let tw = WidgetDraw.size(text, f).width
            let total = dot + gap + tw
            let x0 = t.midX - total / 2
            let cy = body.midY + body.height * 0.1
            e.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: x0, y: cy - dot / 2, width: dot, height: dot)).fill()
            WidgetDraw.text(text, font: f, color: ink, cx: x0 + dot + gap + tw / 2, cy: cy)
            // Thin "time until" bar under the time for the next hour.
            if !e.allDay {
                let mins = e.start.timeIntervalSince(now) / 60
                let frac: CGFloat = ongoing ? CGFloat(min(1, max(0, now.timeIntervalSince(e.start) / max(60, e.end.timeIntervalSince(e.start)))))
                    : CGFloat(max(0, min(1, 1 - mins / 60)))
                let w = t.width * 0.6, h = max(1.5, t.height * 0.045)
                let r = NSRect(x: t.midX - w / 2, y: body.minY + body.height * 0.2, width: w, height: h)
                secondary.withAlphaComponent(0.25).setFill()
                NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2).fill()
                e.color.setFill()
                NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: max(h, w * frac), height: h), xRadius: h / 2, yRadius: h / 2).fill()
            }
        }
    }
}

struct CalendarDetailView: View {
    @ObservedObject var model: CalendarWidget.Model
    let onRequest: () -> Void

    var body: some View {
        switch model.access {
        case .granted: events
        case .notDetermined:
            permission(text: L("Sıradaki etkinliğini burada görmek için Sidepier'e bir kez takvim izni ver. Takvimin yalnızca okunur, bilgiler bu Mac'ten çıkmaz.",
                               "Give Sidepier calendar access once to see your next event here. It is read-only and stays on this Mac."),
                       button: L("Takvime izin ver", "Allow Calendar Access"), action: onRequest)
        case .denied:
            permission(text: L("Takvim izni kapalı. Sistem Ayarları › Gizlilik ve Güvenlik › Takvimler'den Sidepier'i aç.",
                               "Calendar access is off. Turn on Sidepier in System Settings › Privacy & Security › Calendars."),
                       button: L("Sistem Ayarları'nı aç", "Open System Settings"), action: CalendarWidget.openPrivacySettings)
        }
    }

    private func permission(text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(symbol: "calendar.badge.clock", title: L("Takvim", "Calendar"), subtitle: L("İzin gerekli", "Access needed"),
                         tint: Color(nsColor: .systemRed))
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(action: action) {
                Text(button).frame(maxWidth: .infinity)
            }
            .buttonStyle(FilledButtonStyle(tint: Color(nsColor: .systemRed), large: true))
        }
        .padding(14)
        .frame(width: 260)
    }

    private var events: some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailHeader(symbol: "calendar", title: L("Sıradakiler", "Up Next"),
                         subtitle: WidgetFormat.string(model.now, template: "EEEEdMMMM"), tint: Color(nsColor: .systemRed))
            if model.events.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(L("Bugün ve yarın etkinlik yok.", "Nothing today or tomorrow.")).font(.system(size: 12))
                }
                .padding(.vertical, 6)
            } else {
                ForEach(Array(model.events.prefix(5).enumerated()), id: \.element.id) { i, e in
                    row(e, prominent: i == 0)
                }
            }
            Divider()
            Button(L("Takvim'i aç", "Open Calendar")) {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Calendar.app"),
                                                   configuration: NSWorkspace.OpenConfiguration())
            }
            .buttonStyle(.link)
            .font(.system(size: 12))
        }
        .padding(14)
        .frame(width: 290)
    }

    private func when(_ e: CalendarWidget.Event) -> String {
        if e.allDay { return L("Tüm gün", "All day") }
        let day = Calendar.current.isDateInToday(e.start) ? "" : L("Yarın ", "Tomorrow ")
        return day + WidgetFormat.time(e.start) + " – " + WidgetFormat.time(e.end)
    }

    private func row(_ e: CalendarWidget.Event, prominent: Bool) -> some View {
        HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color(nsColor: e.color)).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).font(.system(size: prominent ? 13 : 12, weight: .semibold)).lineLimit(2)
                Text(when(e)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                if prominent {
                    let rel = CalendarWidget.label(for: e, access: .granted, now: model.now)
                    if e.start > model.now, e.start.timeIntervalSince(model.now) <= 3600 {
                        Text(rel).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(nsColor: e.color))
                    }
                }
                if let loc = e.location, e.joinURL == nil {
                    Label(loc, systemImage: "mappin").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if let url = e.joinURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(L("Katıl", "Join"), systemImage: "video.fill").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(FilledButtonStyle(tint: Color(nsColor: .systemGreen)))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(prominent ? 8 : 4)
        .background(prominent ? Color(nsColor: e.color).opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
