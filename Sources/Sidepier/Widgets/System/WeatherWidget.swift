import AppKit
import SwiftUI

// MARK: - Data

struct WeatherReport {
    struct Hour: Identifiable { let id: Int; let label: String; let code: Int; let isDay: Bool; let temp: Double }
    var place: String
    var temp: Double
    var code: Int
    var isDay: Bool
    var feels: Double?
    var wind: Double?
    var humidity: Double?
    var high: Double?
    var low: Double?
    var hours: [Hour]
    var fetchedAt: Date
}

enum WeatherResult {
    case ok(WeatherReport)
    case notFound
    case offline
}

/// Open-Meteo (no key, no location permission). Geocoding results and the last forecast are
/// cached in <config>/weather/cache.json; requests for the same place are shared.
final class WeatherStore {
    static let shared = WeatherStore()

    struct Place: Codable { var name: String; var lat: Double; var lon: Double }
    private struct Cached: Codable { var fetchedAt: Date; var data: Data }
    private struct CacheFile: Codable {
        var places: [String: Place] = [:]
        var forecasts: [String: Cached] = [:]
    }

    static let refreshInterval: TimeInterval = 30 * 60

    private lazy var fileURL = WidgetCache.directory("weather").appendingPathComponent("cache.json")
    private lazy var cache: CacheFile = WidgetCache.read(CacheFile.self, fileURL) ?? CacheFile()
    private var waiting: [String: [(WeatherResult) -> Void]] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        return URLSession(configuration: c)
    }()

    private static var fixture: URL? {
        #if DEV
        ProcessInfo.processInfo.environment["RIHTIM_WEATHER_FIXTURE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        #else
        nil
        #endif
    }

    private func cityKey(_ city: String) -> String {
        city.lowercased(with: Locale(identifier: "tr_TR")).trimmingCharacters(in: .whitespaces)
    }

    private func placeKey(_ p: Place) -> String { String(format: "%.3f,%.3f", p.lat, p.lon) }

    /// Last known report without any network (for an instant first paint).
    func cachedReport(city: String, lat: Double?, lon: Double?) -> WeatherReport? {
        if let f = WeatherStore.fixture, let data = try? Data(contentsOf: f) { return WeatherStore.decode(data, place: city, at: Date()) }
        guard let place = knownPlace(city: city, lat: lat, lon: lon), let c = cache.forecasts[placeKey(place)] else { return nil }
        return WeatherStore.decode(c.data, place: place.name, at: c.fetchedAt)
    }

    private func knownPlace(city: String, lat: Double?, lon: Double?) -> Place? {
        if let lat, let lon { return Place(name: city, lat: lat, lon: lon) }
        return cache.places[cityKey(city)]
    }

    /// Calls back on the main thread.
    func report(city: String, lat: Double?, lon: Double?, force: Bool = false, _ done: @escaping (WeatherResult) -> Void) {
        if let f = WeatherStore.fixture {
            if let data = try? Data(contentsOf: f), let r = WeatherStore.decode(data, place: city, at: Date()) { done(.ok(r)) } else { done(.offline) }
            return
        }
        let key = "\(cityKey(city))|\(lat ?? 0)|\(lon ?? 0)"
        if waiting[key] != nil { waiting[key]?.append(done); return }
        waiting[key] = [done]
        let finish: (WeatherResult) -> Void = { [weak self] r in
            DispatchQueue.main.async {
                let cbs = self?.waiting.removeValue(forKey: key) ?? []
                cbs.forEach { $0(r) }
            }
        }
        if let place = knownPlace(city: city, lat: lat, lon: lon) {
            forecast(place, force: force, finish)
        } else {
            geocode(city) { [weak self] place, reachable in
                guard let self else { return }
                guard let place else { finish(reachable ? .notFound : .offline); return }
                DispatchQueue.main.async {
                    self.cache.places[self.cityKey(city)] = place
                    self.save()
                    self.forecast(place, force: force, finish)
                }
            }
        }
    }

    private func save() { WidgetCache.write(cache, fileURL) }

    private func geocode(_ city: String, _ done: @escaping (Place?, Bool) -> Void) {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: city), .init(name: "count", value: "1"),
                        .init(name: "language", value: Lang.isTurkish ? "tr" : "en"), .init(name: "format", value: "json")]
        CappedFetch.start(URLRequest(url: c.url!), in: session) { data, resp, _ in
            guard let data, (resp as? HTTPURLResponse)?.statusCode == 200 else { done(nil, false); return }
            struct R: Decodable { struct P: Decodable { let name: String; let latitude: Double; let longitude: Double }; let results: [P]? }
            guard let p = (try? JSONDecoder().decode(R.self, from: data))?.results?.first else { done(nil, true); return }
            done(Place(name: p.name, lat: p.latitude, lon: p.longitude), true)
        }
    }

    private func forecast(_ place: Place, force: Bool, _ done: @escaping (WeatherResult) -> Void) {
        let k = placeKey(place)
        let cached = cache.forecasts[k]
        if !force, let cached, Date().timeIntervalSince(cached.fetchedAt) < WeatherStore.refreshInterval - 60,
           let r = WeatherStore.decode(cached.data, place: place.name, at: cached.fetchedAt) {
            done(.ok(r))
            return
        }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", place.lat)),
            .init(name: "longitude", value: String(format: "%.4f", place.lon)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day,apparent_temperature,wind_speed_10m,relative_humidity_2m"),
            .init(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,weather_code"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "2"),
        ]
        CappedFetch.start(URLRequest(url: c.url!), in: session) { [weak self] data, resp, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let now = Date()
                if let data, (resp as? HTTPURLResponse)?.statusCode == 200, let r = WeatherStore.decode(data, place: place.name, at: now) {
                    self.cache.forecasts[k] = Cached(fetchedAt: now, data: data)
                    self.save()
                    done(.ok(r))
                } else if let cached, let r = WeatherStore.decode(cached.data, place: place.name, at: cached.fetchedAt) {
                    done(.ok(r)) // stale beats nothing
                } else {
                    done(.offline)
                }
            }
        }
    }

    private struct OM: Decodable {
        struct Current: Decodable {
            let time: String
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int?
            let apparent_temperature: Double?
            let wind_speed_10m: Double?
            let relative_humidity_2m: Double?
        }
        struct Hourly: Decodable { let time: [String]; let temperature_2m: [Double?]; let weather_code: [Int?]; let is_day: [Int?]? }
        struct Daily: Decodable { let temperature_2m_max: [Double?]; let temperature_2m_min: [Double?] }
        let current: Current
        let hourly: Hourly?
        let daily: Daily?
    }

    static func decode(_ data: Data, place: String, at: Date) -> WeatherReport? {
        guard let om = try? JSONDecoder().decode(OM.self, from: data) else { return nil }
        var hours: [WeatherReport.Hour] = []
        if let h = om.hourly {
            let prefix = String(om.current.time.prefix(13)) // "2026-11-23T11"
            if let start = h.time.firstIndex(where: { $0.hasPrefix(prefix) }) {
                // The lists come from the server: never index past the shortest one.
                let end = min(h.time.count, h.temperature_2m.count, h.weather_code.count, h.is_day?.count ?? .max, start + 7)
                for i in start..<max(start, end) {
                    guard let t = h.temperature_2m[i], let code = h.weather_code[i] else { continue }
                    let hh = Int(h.time[i].dropFirst(11).prefix(2)) ?? 0
                    let label = i == start ? L("Şimdi", "Now") : (Lang.isTurkish ? String(format: "%02d", hh) : "\(hh % 12 == 0 ? 12 : hh % 12)\(hh < 12 ? "a" : "p")")
                    hours.append(.init(id: i, label: label, code: code, isDay: (h.is_day?[i] ?? 1) == 1, temp: t))
                }
            }
        }
        return WeatherReport(place: place, temp: om.current.temperature_2m, code: om.current.weather_code,
                             isDay: (om.current.is_day ?? 1) == 1, feels: om.current.apparent_temperature,
                             wind: om.current.wind_speed_10m, humidity: om.current.relative_humidity_2m,
                             high: om.daily?.temperature_2m_max.first ?? nil, low: om.daily?.temperature_2m_min.first ?? nil,
                             hours: hours, fetchedAt: at)
    }
}

enum WMO {
    enum Sky { case clear, cloudy, wet, snow, storm }

    static func sky(_ code: Int) -> Sky {
        switch code {
        case 0, 1, 2: return .clear
        case 3, 45, 48: return .cloudy
        case 71...77, 85, 86: return .snow
        case 95...99: return .storm
        default: return .wet
        }
    }

    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: return day ? "sun.max.fill" : "moon.stars.fill"
        case 1: return day ? "sun.max.fill" : "moon.fill"
        case 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61, 63: return "cloud.rain.fill"
        case 65: return "cloud.heavyrain.fill"
        case 71, 73, 75, 85, 86: return "cloud.snow.fill"
        case 77: return "snowflake"
        case 80, 81: return day ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 82: return "cloud.heavyrain.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func text(_ code: Int) -> String {
        switch code {
        case 0: return L("Açık", "Clear")
        case 1: return L("Çoğunlukla açık", "Mostly clear")
        case 2: return L("Parçalı bulutlu", "Partly cloudy")
        case 3: return L("Kapalı", "Overcast")
        case 45, 48: return L("Sisli", "Fog")
        case 51, 53, 55: return L("Çiseleme", "Drizzle")
        case 56, 57: return L("Donan çiseleme", "Freezing drizzle")
        case 61: return L("Hafif yağmur", "Light rain")
        case 63: return L("Yağmur", "Rain")
        case 65: return L("Kuvvetli yağmur", "Heavy rain")
        case 66, 67: return L("Donan yağmur", "Freezing rain")
        case 71: return L("Hafif kar", "Light snow")
        case 73: return L("Kar", "Snow")
        case 75: return L("Yoğun kar", "Heavy snow")
        case 77: return L("Kar taneleri", "Snow grains")
        case 80, 81: return L("Sağanak", "Showers")
        case 82: return L("Kuvvetli sağanak", "Heavy showers")
        case 85, 86: return L("Kar sağanağı", "Snow showers")
        case 95: return L("Gök gürültülü fırtına", "Thunderstorm")
        case 96, 99: return L("Dolu ile fırtına", "Thunderstorm with hail")
        default: return ""
        }
    }

    /// Sky gradient (top, bottom) like the Weather app.
    static func gradient(_ code: Int, day: Bool) -> (NSColor, NSColor) {
        func c(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
        switch (sky(code), day) {
        case (.clear, true): return (c(74, 154, 255), c(28, 98, 214))
        case (.cloudy, true): return (c(124, 150, 184), c(76, 102, 138))
        case (.snow, true): return (c(150, 172, 202), c(98, 122, 158))
        case (.wet, true), (.storm, true): return (c(96, 112, 136), c(54, 66, 86))
        case (.clear, false): return (c(34, 46, 104), c(10, 16, 48))
        default: return (c(48, 58, 82), c(20, 25, 38))
        }
    }

    /// Whole number for display; a broken server answer can't overflow Int.
    static func whole(_ v: Double) -> Int { Int(min(max(v, -999), 999).rounded()) }
    static func temp(_ t: Double) -> String { "\(whole(t))°" }
}

// MARK: - Widget

final class WeatherModel: ObservableObject {
    enum Status { case noCity, loading, ok(WeatherReport), notFound, offline }
    @Published var status: Status = .loading
    @Published var city = ""
}

final class WeatherWidget: SystemWidget {
    private let tile = WeatherTileCanvas()
    private let model = WeatherModel()
    private lazy var ticker = AlignedTicker(interval: WeatherStore.refreshInterval) { [weak self] in self?.refresh(force: true) }
    private var lastFetch: Date?

    init(item: DockItem) {
        super.init(item: item, canvas: tile)
        loadCached()
    }

    private var city: String? { option("city") }
    private var lat: Double? { option("lat").flatMap(Double.init) }
    private var lon: Double? { option("lon").flatMap(Double.init) }

    private func loadCached() {
        guard let city else { apply(.noCity); return }
        model.city = city
        if let r = WeatherStore.shared.cachedReport(city: city, lat: lat, lon: lon) {
            apply(.ok(r))
        } else {
            apply(.loading)
        }
    }

    private func refresh(force: Bool = false) {
        guard let city else { apply(.noCity); return }
        lastFetch = Date()
        WeatherStore.shared.report(city: city, lat: lat, lon: lon, force: force) { [weak self] r in
            guard let self, self.city == city else { return }
            switch r {
            case let .ok(rep): self.apply(.ok(rep))
            case .notFound: self.apply(.notFound)
            case .offline:
                if case .ok = self.model.status { return } // keep what we show
                self.apply(.offline)
            }
        }
    }

    private func apply(_ s: WeatherModel.Status) {
        model.status = s
        model.city = city ?? ""
        tile.status = s
        switch s {
        case .noCity: setLabel(L("Şehir seç", "Choose city"))
        case let .ok(r): setLabel(city.map { Self.shortCity($0) } ?? r.place)
        default: setLabel(city.map { Self.shortCity($0) } ?? "")
        }
    }

    private static func shortCity(_ c: String) -> String {
        c.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? c
    }

    override func activeChanged(_ active: Bool) {
        if active {
            let stale = lastFetch.map { Date().timeIntervalSince($0) > WeatherStore.refreshInterval } ?? true
            if stale { refresh() }
            ticker.start()
        } else {
            ticker.stop()
        }
    }

    override func specChanged(from old: WidgetSpec) {
        guard old.options["city"] != spec.options["city"] || old.options["lat"] != spec.options["lat"] || old.options["lon"] != spec.options["lon"] else { return }
        lastFetch = nil
        loadCached()
        if isActive || city != nil { refresh() }
    }

    override func teardown() {
        ticker.stop()
        super.teardown()
    }

    override func menuItems() -> [NSMenuItem] {
        guard city != nil else { return [] }
        return [menuItem(L("Havayı yenile", "Refresh Weather"), symbol: "arrow.clockwise") { [weak self] in self?.refresh(force: true) }, .separator()]
    }

    override func makeDetailView() -> NSView? { widgetDetail(WeatherDetailView(model: model)) }

    #if DEV
    /// Gallery: fetch once without waiting for activation.
    func primeForGallery() { refresh() }
    #endif
}

final class WeatherTileCanvas: WidgetCanvas {
    var status: WeatherModel.Status = .loading { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let t = tileRect
        let dark = isDark
        switch status {
        case let .ok(r):
            let (top, bottom) = WMO.gradient(r.code, day: r.isDay)
            WidgetDraw.drawTile(t, top: top, bottom: bottom, hairline: NSColor(white: 1, alpha: 0.14))
            let sym = WidgetDraw.symbol(WMO.symbol(r.code, day: r.isDay), pointSize: 64, weight: .medium, multicolor: true)
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.18)
            sh.shadowOffset = NSSize(width: 0, height: -t.height * 0.01)
            sh.shadowBlurRadius = t.height * 0.03
            sh.set()
            WidgetDraw.drawSymbol(sym, cx: t.midX, cy: t.midY + t.height * 0.17, h: t.height * 0.40)
            let temp = WMO.temp(r.temp)
            let f = WidgetDraw.font(t.height * 0.33, .semibold)
            // Offset by half the degree sign so the digits look centered.
            let deg = WidgetDraw.size("°", f).width
            WidgetDraw.text(temp, font: f, color: .white, cx: t.midX + deg * 0.3, cy: t.minY + t.height * 0.27)
            NSGraphicsContext.restoreGraphicsState()
        case .loading:
            let (top, bottom) = WMO.gradient(2, day: true)
            WidgetDraw.drawTile(t, top: top, bottom: bottom, hairline: NSColor(white: 1, alpha: 0.14))
            WidgetDraw.drawSymbol(WidgetDraw.symbol("cloud.sun.fill", pointSize: 64, weight: .medium, color: NSColor(white: 1, alpha: 0.55)),
                                  cx: t.midX, cy: t.midY + t.height * 0.17, h: t.height * 0.40)
            WidgetDraw.text("–°", font: WidgetDraw.font(t.height * 0.33, .semibold), color: NSColor(white: 1, alpha: 0.7),
                            cx: t.midX, cy: t.minY + t.height * 0.27)
        case .noCity, .notFound, .offline:
            WidgetDraw.drawNeutralTile(t, dark: dark)
            let (sym, cap): (String, String) = {
                switch status {
                case .noCity: return ("mappin.and.ellipse", L("Şehir seç", "Set city"))
                case .notFound: return ("questionmark.circle", L("Bulunamadı", "Not found"))
                default: return ("wifi.slash", L("Bağlantı yok", "Offline"))
                }
            }()
            let secondary = dark ? NSColor(white: 1, alpha: 0.6) : NSColor(white: 0, alpha: 0.5)
            let showCap = t.width >= 40
            WidgetDraw.drawSymbol(WidgetDraw.symbol(sym, pointSize: 64, weight: .medium, color: NSColor.systemBlue),
                                  cx: t.midX, cy: showCap ? t.midY + t.height * 0.1 : t.midY, h: t.height * 0.36)
            if showCap {
                let f = WidgetDraw.fitting(cap, width: t.width * 0.84, max: t.height * 0.14, weight: .semibold)
                WidgetDraw.text(cap, font: f, color: secondary, cx: t.midX, cy: t.minY + t.height * 0.22)
            }
        }
    }
}

struct WeatherDetailView: View {
    @ObservedObject var model: WeatherModel

    var body: some View {
        Group {
            switch model.status {
            case let .ok(r): report(r)
            case .noCity:
                message(symbol: "mappin.and.ellipse", title: L("Şehir seç", "Choose a city"),
                        text: L("Ayarlar'da bu eklentiye bir şehir yaz (ör. İstanbul). Konum izni gerekmez.",
                                "Type a city for this widget in Settings (e.g. London). No location access needed."),
                        button: L("Ayarları aç", "Open Settings")) { SettingsWindowController.shared.show() }
            case .notFound:
                message(symbol: "questionmark.circle", title: L("Şehir bulunamadı", "City not found"),
                        text: L("“\(model.city)” bulunamadı. Ayarlar'da adını kontrol et.", "“\(model.city)” wasn't found. Check the name in Settings."),
                        button: L("Ayarları aç", "Open Settings")) { SettingsWindowController.shared.show() }
            case .offline:
                message(symbol: "wifi.slash", title: L("Bağlantı yok", "Offline"),
                        text: L("Hava durumu alınamadı. İnternet gelince kendiliğinden yenilenir.", "Couldn't load the weather. It refreshes on its own once you're online."),
                        button: nil, action: {})
            case .loading:
                ProgressView().controlSize(.small).frame(width: 260, height: 80)
            }
        }
    }

    private func report(_ r: WeatherReport) -> some View {
        let (top, bottom) = WMO.gradient(r.code, day: r.isDay)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(model.city.isEmpty ? r.place : model.city).font(.system(size: 15, weight: .semibold))
                        Text(WMO.temp(r.temp)).font(.system(size: 44, weight: .light, design: .rounded))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Image(systemName: WMO.symbol(r.code, day: r.isDay))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 30))
                        Text(WMO.text(r.code)).font(.system(size: 12, weight: .medium))
                        if let hi = r.high, let lo = r.low {
                            Text(L("Y:", "H:") + WMO.temp(hi) + "  " + L("D:", "L:") + WMO.temp(lo))
                                .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        }
                    }
                }
                if !r.hours.isEmpty {
                    Divider().overlay(Color.white.opacity(0.3))
                    HStack(spacing: 0) {
                        ForEach(r.hours) { h in
                            VStack(spacing: 6) {
                                Text(h.label).font(.system(size: 11, weight: .semibold)).opacity(0.85)
                                Image(systemName: WMO.symbol(h.code, day: h.isDay))
                                    .symbolRenderingMode(.multicolor)
                                    .font(.system(size: 15))
                                    .frame(height: 18)
                                Text(WMO.temp(h.temp)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(LinearGradient(colors: [Color(nsColor: top), Color(nsColor: bottom)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(spacing: 6) {
                if let f = r.feels { StatRow(title: L("Hissedilen", "Feels like"), value: WMO.temp(f)) }
                if let w = r.wind { StatRow(title: L("Rüzgâr", "Wind"), value: L("\(WMO.whole(w)) km/sa", "\(WMO.whole(w)) km/h")) }
                if let h = r.humidity { StatRow(title: L("Nem", "Humidity"), value: WidgetFormat.percent(WMO.whole(h))) }
            }
            .padding(.horizontal, 4)
            .padding(.top, 12)

            HStack {
                Link("Open-Meteo.com", destination: URL(string: "https://open-meteo.com")!)
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Text("· " + WidgetFormat.time(r.fetchedAt))
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                if FileManager.default.fileExists(atPath: "/System/Applications/Weather.app") {
                    Button(L("Hava Durumu'nu aç", "Open Weather")) {
                        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Weather.app"),
                                                           configuration: NSWorkspace.OpenConfiguration())
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 10)
        }
        .padding(10)
        .frame(width: 290)
    }

    private func message(symbol: String, title: String, text: String, button: String?, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailHeader(symbol: symbol, title: title, tint: .blue)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let button {
                Button(button, action: action).buttonStyle(FilledButtonStyle(tint: .blue))
            }
        }
        .padding(14)
        .frame(width: 250)
    }
}
