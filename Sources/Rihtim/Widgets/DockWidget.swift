import AppKit

/// A live widget shown in a dock cell (kind == .widget). OWNER of this contract: integrator.
/// Dock agent hosts `view` in the cell's icon square; widget agents implement concrete widgets.
protocol DockWidget: AnyObject {
    /// Square content drawn in the cell's icon area. The cell sets its frame (icon size × icon size)
    /// and may resize it during magnification — use autoresizing / layout, never fixed sizes.
    var view: NSView { get }
    /// Text under the icon when labels are on (e.g. "14:32", song title). Keep it short.
    var label: String { get }
    /// Optional small count/status badge text (e.g. "12:04" left on a timer). nil = none.
    var badge: String? { get }
    /// Call after `label`/`badge` change so the cell refreshes them. Set by the cell.
    var onChange: (() -> Void)? { get set }
    /// Click on the widget. `anchor` = the cell's icon frame in screen coordinates.
    func click(anchor: NSRect, edge: DockEdge, screen: NSScreen)
    /// Extra context-menu entries (shown above the dock's own entries).
    func menuItems() -> [NSMenuItem]
    /// true while the dock is on screen. Pause timers/streams when false (battery). Music keeps
    /// listening while inactive only if it provides `peekView`.
    func setActive(_ active: Bool)
    /// Small view (≈ 30×30 pt for a vertical dock) shown at the screen edge while the dock is
    /// hidden, e.g. album art + moving bars. nil = nothing. Read again after `onChange`.
    var peekView: NSView? { get }
    /// Called when the item's options were edited in Settings.
    func update(spec: WidgetSpec)
    /// Stop everything (item removed / dock rebuilt).
    func teardown()
}

extension DockWidget {
    var badge: String? { nil }
    var peekView: NSView? { nil }
    func menuItems() -> [NSMenuItem] { [] }
    func update(spec: WidgetSpec) {}
}

enum WidgetRegistry {
    /// Creates the live widget for a `.widget` item. Never returns nil for a known type once
    /// the widget agents are done (until then: nil → the cell shows the type's SF Symbol).
    static func make(_ item: DockItem) -> DockWidget? {
        guard let spec = item.widget else { return nil }
        switch spec.type {
        case .music: return MusicWidgets.make(item)
        default: return SystemWidgets.make(item)
        }
    }

    /// Order shown in the Settings widget library.
    static let catalog: [WidgetType] = [.music, .clock, .date, .calendar, .weather, .battery, .cpu, .memory, .timer, .link]
}

extension WidgetType {
    var title: String {
        switch self {
        case .music: return L("Müzik", "Music")
        case .clock: return L("Saat", "Clock")
        case .date: return L("Tarih", "Date")
        case .battery: return L("Pil", "Battery")
        case .cpu: return L("İşlemci", "CPU")
        case .memory: return L("Bellek", "Memory")
        case .timer: return L("Zamanlayıcı", "Timer")
        case .link: return L("Web bağlantısı", "Web Link")
        case .weather: return L("Hava durumu", "Weather")
        case .calendar: return L("Takvim", "Calendar")
        }
    }

    var symbol: String {
        switch self {
        case .music: return "music.note"
        case .clock: return "clock"
        case .date: return "calendar"
        case .battery: return "battery.75percent"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .timer: return "timer"
        case .link: return "link"
        case .weather: return "cloud.sun"
        case .calendar: return "calendar.badge.clock"
        }
    }

    /// One-line description for the widget library.
    var blurb: String {
        switch self {
        case .music: return L("Çalan şarkı, kapak, oynat/durdur, ileri/geri. Spotify, Müzik ve tarayıcılar.", "Now playing with artwork and controls. Spotify, Music and browsers.")
        case .clock: return L("Saat ve tarih.", "Time and date.")
        case .date: return L("Bugünün günü, takvim simgesi gibi.", "Today's date as a calendar icon.")
        case .battery: return L("Pil yüzdesi ve şarj durumu.", "Battery level and charging.")
        case .cpu: return L("İşlemci kullanımı.", "Processor load.")
        case .memory: return L("Bellek kullanımı.", "Memory pressure.")
        case .timer: return L("Pomodoro / geri sayım, bitince ses.", "Pomodoro / countdown with a chime.")
        case .link: return L("Bir web sitesini simgesiyle aç.", "Open a website, shown with its icon.")
        case .weather: return L("Yazdığın şehrin havası. Konum izni istemez.", "Weather for a city you type. No location access.")
        case .calendar: return L("Sıradaki etkinlik ve toplantıya katıl düğmesi. Takvim izni ister.", "Next event with a join button. Asks for Calendar access.")
        }
    }
}
