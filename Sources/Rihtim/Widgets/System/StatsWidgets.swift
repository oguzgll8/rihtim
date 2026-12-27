import AppKit
import IOKit.ps
import SwiftUI

// MARK: - Battery

struct BatteryInfo: Equatable {
    var present = false
    var percent = 0
    var charging = false
    var onAC = false
    var charged = false
    var minutesToEmpty: Int?
    var minutesToFull: Int?
    var lowPower = false

    static func read() -> BatteryInfo {
        var info = BatteryInfo()
        info.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return info }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  (d[kIOPSIsPresentKey] as? Bool) ?? true else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            info.present = true
            info.percent = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            info.charging = d[kIOPSIsChargingKey] as? Bool ?? false
            info.onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            info.charged = d[kIOPSIsChargedKey] as? Bool ?? false
            if let m = d[kIOPSTimeToEmptyKey] as? Int, m > 0, !info.onAC { info.minutesToEmpty = m }
            if let m = d[kIOPSTimeToFullChargeKey] as? Int, m > 0, info.charging { info.minutesToFull = m }
            break
        }
        return info
    }

    var isLow: Bool { present && percent <= 20 && !charging && !onAC }

    var color: NSColor {
        if isLow { return .systemRed }
        if lowPower && !onAC { return .systemYellow }
        return .systemGreen
    }

    var stateText: String {
        if !present { return L("Bu Mac'te pil yok", "This Mac has no battery") }
        if charging { return L("Şarj oluyor", "Charging") }
        if onAC { return charged || percent >= 99 ? L("Tam dolu, prizde", "Charged, on power") : L("Prizde, şarj beklemede", "On power, not charging") }
        return L("Pille çalışıyor", "On battery")
    }
}

final class BatteryModel: ObservableObject {
    @Published var info = BatteryInfo()
}

/// Battery ring with %. Updates from IOKit power-source notifications (no polling, no permission).
final class BatteryWidget: SystemWidget {
    private let gauge = GaugeCanvas()
    private let model = BatteryModel()
    private var source: CFRunLoopSource?
    private let preview: String?

    init(item: DockItem) {
        preview = item.widget?.options["preview"]
        super.init(item: item, canvas: gauge)
        refresh(animated: false)
    }

    deinit { stopListening() }

    private func read() -> BatteryInfo {
        if preview == "nobattery" { return BatteryInfo() }
        return BatteryInfo.read()
    }

    func refresh(animated: Bool = true) {
        let info = read()
        model.info = info
        if !info.present {
            gauge.placeholderSymbol = "powerplug.fill"
            gauge.caption = L("Pil yok", "No battery")
            setLabel(L("Pil yok", "No battery"))
            return
        }
        gauge.placeholderSymbol = nil
        gauge.ringColor = info.color
        gauge.set(value: CGFloat(info.percent) / 100, animated: animated)
        var parts: [GaugeCanvas.Part] = []
        if info.charging || (info.onAC && info.charged) {
            parts.append(.symbol(info.charging ? "bolt.fill" : "powerplug.fill", scale: 0.62, color: info.charging ? .systemGreen : nil))
            parts.append(.text("\(info.percent)", scale: 1))
        } else if Lang.isTurkish {
            parts = [.text("%", scale: 0.55), .text("\(info.percent)", scale: 1)]
        } else {
            parts = [.text("\(info.percent)", scale: 1), .text("%", scale: 0.55)]
        }
        gauge.parts = parts
        gauge.valueColor = info.isLow ? .systemRed : nil
        gauge.caption = nil
        setLabel(WidgetFormat.percent(info.percent))
    }

    private func startListening() {
        guard source == nil else { return }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let w = Unmanaged<BatteryWidget>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { w.refresh() }
        }, ctx)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        source = src
    }

    private func stopListening() {
        guard let src = source else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
        CFRunLoopSourceInvalidate(src)
        source = nil
    }

    override func activeChanged(_ active: Bool) {
        if active {
            refresh(animated: false)
            startListening()
        } else {
            stopListening()
        }
    }

    override func teardown() {
        stopListening()
        super.teardown()
    }

    override func makeDetailView() -> NSView? { widgetDetail(BatteryDetailView(model: model)) }
}

struct BatteryDetailView: View {
    @ObservedObject var model: BatteryModel

    var body: some View {
        let i = model.info
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(symbol: i.charging ? "battery.100percent.bolt" : "battery.75percent", title: L("Pil", "Battery"),
                         subtitle: i.stateText, tint: Color(nsColor: i.present ? i.color : .secondaryLabelColor))
            if i.present {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(WidgetFormat.percent(i.percent))
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Spacer()
                    if i.lowPower {
                        Label(L("Düşük güç", "Low Power"), systemImage: "leaf.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(nsColor: .systemYellow))
                    }
                }
                MeterBar(value: Double(i.percent) / 100, tint: Color(nsColor: i.color))
                VStack(spacing: 6) {
                    StatRow(title: L("Güç kaynağı", "Power source"), value: i.onAC ? L("Adaptör", "Power adapter") : L("Pil", "Battery"))
                    if let m = i.minutesToEmpty {
                        StatRow(title: L("Kalan süre", "Time left"), value: WidgetFormat.hoursMinutes(m))
                    }
                    if let m = i.minutesToFull {
                        StatRow(title: L("Dolmasına", "Until full"), value: WidgetFormat.hoursMinutes(m))
                    }
                }
            } else {
                Text(L("Bu Mac prizle çalışıyor; gösterilecek pil yok.", "This Mac runs on mains power; there is no battery to show."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Button(L("Pil ayarları…", "Battery Settings…")) {
                if let u = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(u) }
            }
            .buttonStyle(.link)
            .font(.system(size: 12))
        }
        .padding(14)
        .frame(width: 240)
    }
}

// MARK: - CPU / memory sampling

enum HostStats {
    static let host = mach_host_self()

    struct CPUTicks { var user: UInt64 = 0, system: UInt64 = 0, idle: UInt64 = 0, nice: UInt64 = 0
        var total: UInt64 { user + system + idle + nice }
    }

    static func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return CPUTicks(user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1),
                        idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3))
    }

    static func perCoreTicks() -> [CPUTicks] {
        var n: natural_t = 0
        var arr: processor_info_array_t?
        var cnt: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &n, &arr, &cnt) == KERN_SUCCESS, let arr else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: arr), vm_size_t(Int(cnt) * MemoryLayout<integer_t>.stride)) }
        var out: [CPUTicks] = []
        let stride = Int(CPU_STATE_MAX)
        for i in 0..<Int(n) {
            let b = i * stride
            out.append(CPUTicks(user: UInt64(UInt32(bitPattern: arr[b + Int(CPU_STATE_USER)])),
                                system: UInt64(UInt32(bitPattern: arr[b + Int(CPU_STATE_SYSTEM)])),
                                idle: UInt64(UInt32(bitPattern: arr[b + Int(CPU_STATE_IDLE)])),
                                nice: UInt64(UInt32(bitPattern: arr[b + Int(CPU_STATE_NICE)]))))
        }
        return out
    }

    struct Memory {
        var total: UInt64 = ProcessInfo.processInfo.physicalMemory
        var app: UInt64 = 0, wired: UInt64 = 0, compressed: UInt64 = 0, cached: UInt64 = 0
        var swapUsed: UInt64 = 0
        var pressure: Int = 1 // 1 normal, 2 warning, 4 critical
        var used: UInt64 { app + wired + compressed }
        var fraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }
    }

    static func memory() -> Memory? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let page = UInt64(vm_kernel_page_size)
        var m = Memory()
        let anon = UInt64(vm.internal_page_count), purgeable = UInt64(vm.purgeable_count)
        m.app = (anon > purgeable ? anon - purgeable : 0) * page
        m.wired = UInt64(vm.wire_count) * page
        m.compressed = UInt64(vm.compressor_page_count) * page
        m.cached = (UInt64(vm.external_page_count) + purgeable) * page
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { m.swapUsed = swap.xsu_used }
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 { m.pressure = Int(level) }
        return m
    }

    static var chipName: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static func usage(_ a: CPUTicks, _ b: CPUTicks) -> (user: Double, system: Double, total: Double) {
        let total = Double(b.total &- a.total)
        guard total > 0 else { return (0, 0, 0) }
        let user = Double((b.user &- a.user) &+ (b.nice &- a.nice)) / total
        let sys = Double(b.system &- a.system) / total
        return (user, sys, min(1, user + sys))
    }
}

final class CPUModel: ObservableObject {
    @Published var user = 0.0
    @Published var system = 0.0
    @Published var total = 0.0
    @Published var cores: [Double] = []
    @Published var load: [Double] = [0, 0, 0]
    var detailOpen = false
}

/// CPU load ring, sampled every 2 s only while visible.
final class CPUWidget: SystemWidget {
    private let gauge = GaugeCanvas()
    private let model = CPUModel()
    private var last: HostStats.CPUTicks?
    private var lastCores: [HostStats.CPUTicks] = []
    private lazy var ticker = AlignedTicker(interval: 2) { [weak self] in self?.sample(animated: true) }

    init(item: DockItem) {
        super.init(item: item, canvas: gauge)
        gauge.caption = L("CPU", "CPU")
        last = HostStats.cpuTicks()
        show(0, animated: false)
    }

    private func sample(animated: Bool) {
        guard let now = HostStats.cpuTicks() else { return }
        if let last {
            let u = HostStats.usage(last, now)
            model.user = u.user
            model.system = u.system
            model.total = u.total
            show(u.total, animated: animated)
        }
        last = now
        if WidgetPopover.shared.isShowing(owner: self) || model.detailOpen { sampleDetail() }
    }

    private func sampleDetail() {
        let cores = HostStats.perCoreTicks()
        if cores.count == lastCores.count {
            model.cores = zip(lastCores, cores).map { HostStats.usage($0, $1).total }
        } else {
            model.cores = cores.map { _ in model.total }
        }
        lastCores = cores
        var l = [Double](repeating: 0, count: 3)
        if getloadavg(&l, 3) == 3 { model.load = l }
    }

    private func show(_ v: Double, animated: Bool) {
        let pct = Int((v * 100).rounded())
        gauge.ringColor = WidgetDraw.loadColor(v, warn: 0.6, high: 0.85)
        gauge.set(value: CGFloat(max(0.02, v)), animated: animated)
        gauge.parts = Lang.isTurkish ? [.text("%", scale: 0.55), .text("\(pct)", scale: 1)] : [.text("\(pct)", scale: 1), .text("%", scale: 0.55)]
        setLabel(L("CPU ", "CPU ") + WidgetFormat.percent(pct))
    }

    override func activeChanged(_ active: Bool) {
        if active {
            sample(animated: false)
            ticker.start()
        } else {
            ticker.stop()
        }
    }

    override func teardown() {
        ticker.stop()
        super.teardown()
    }

    #if DEV
    /// For the gallery: fill the detail model once.
    func primeDetail() {
        model.detailOpen = true
        sampleDetail()
    }
    #endif

    override func click(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        sampleDetail()
        super.click(anchor: anchor, edge: edge, screen: screen)
    }

    override func makeDetailView() -> NSView? { widgetDetail(CPUDetailView(model: model)) }
}

struct CPUDetailView: View {
    @ObservedObject var model: CPUModel
    private let chip = HostStats.chipName

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(symbol: "cpu", title: L("İşlemci", "CPU"), subtitle: chip.isEmpty ? nil : chip,
                         tint: Color(nsColor: WidgetDraw.loadColor(model.total)))
            HStack(alignment: .firstTextBaseline) {
                Text(WidgetFormat.percent(Int((model.total * 100).rounded())))
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                Text(L("kullanımda", "in use")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if !model.cores.isEmpty {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(model.cores.enumerated()), id: \.offset) { _, v in
                        GeometryReader { g in
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(Color(nsColor: WidgetDraw.loadColor(v)).gradient)
                                    .frame(height: max(2, g.size.height * v))
                            }
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
                        }
                    }
                }
                .frame(height: 34)
                .animation(.spring(response: 0.5, dampingFraction: 0.85), value: model.cores)
                Text(L("\(model.cores.count) çekirdek", "\(model.cores.count) cores"))
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            VStack(spacing: 6) {
                StatRow(title: L("Kullanıcı", "User"), value: WidgetFormat.percent(Int((model.user * 100).rounded())), tint: .blue)
                StatRow(title: L("Sistem", "System"), value: WidgetFormat.percent(Int((model.system * 100).rounded())), tint: .red)
                StatRow(title: L("Yük ortalaması", "Load average"),
                        value: model.load.map { String(format: "%.2f", $0).replacingOccurrences(of: ".", with: Lang.isTurkish ? "," : ".") }
                            .joined(separator: "  "))
            }
            Divider()
            ActivityMonitorButton()
        }
        .padding(14)
        .frame(width: 250)
    }
}

struct ActivityMonitorButton: View {
    var body: some View {
        Button(L("Etkinlik Monitörü'nü aç", "Open Activity Monitor")) {
            let u = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
            NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration())
        }
        .buttonStyle(.link)
        .font(.system(size: 12))
    }
}

final class MemoryModel: ObservableObject {
    @Published var mem = HostStats.Memory()
}

/// Memory use ring (app + wired + compressed, like Activity Monitor), every 2 s while visible.
final class MemoryWidget: SystemWidget {
    private let gauge = GaugeCanvas()
    private let model = MemoryModel()
    private lazy var ticker = AlignedTicker(interval: 2) { [weak self] in self?.sample(animated: true) }

    init(item: DockItem) {
        super.init(item: item, canvas: gauge)
        gauge.caption = L("RAM", "RAM")
        sample(animated: false)
    }

    static func color(_ m: HostStats.Memory) -> NSColor {
        if m.pressure >= 4 { return .systemRed }
        if m.pressure >= 2 { return .systemOrange }
        return WidgetDraw.loadColor(m.fraction, warn: 0.8, high: 0.92)
    }

    private func sample(animated: Bool) {
        guard let m = HostStats.memory() else { return }
        model.mem = m
        let pct = Int((m.fraction * 100).rounded())
        gauge.ringColor = MemoryWidget.color(m)
        gauge.set(value: CGFloat(m.fraction), animated: animated)
        gauge.parts = Lang.isTurkish ? [.text("%", scale: 0.55), .text("\(pct)", scale: 1)] : [.text("\(pct)", scale: 1), .text("%", scale: 0.55)]
        setLabel(WidgetFormat.bytes(m.used))
    }

    override func activeChanged(_ active: Bool) {
        if active {
            sample(animated: false)
            ticker.start()
        } else {
            ticker.stop()
        }
    }

    override func teardown() {
        ticker.stop()
        super.teardown()
    }

    override func makeDetailView() -> NSView? { widgetDetail(MemoryDetailView(model: model)) }
}

struct MemoryDetailView: View {
    @ObservedObject var model: MemoryModel

    var body: some View {
        let m = model.mem
        let tint = Color(nsColor: MemoryWidget.color(m))
        VStack(alignment: .leading, spacing: 12) {
            DetailHeader(symbol: "memorychip", title: L("Bellek", "Memory"),
                         subtitle: L("Toplam ", "Total ") + WidgetFormat.bytes(m.total), tint: tint)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(WidgetFormat.bytes(m.used))
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                Text(L("kullanılıyor", "used")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            // Stacked bar: app / wired / compressed.
            GeometryReader { g in
                let w = g.size.width
                let t = Double(max(1, m.total))
                HStack(spacing: 1.5) {
                    Rectangle().fill(Color.blue.gradient).frame(width: w * Double(m.app) / t)
                    Rectangle().fill(Color.orange.gradient).frame(width: w * Double(m.wired) / t)
                    Rectangle().fill(Color.purple.gradient).frame(width: w * Double(m.compressed) / t)
                    Spacer(minLength: 0)
                }
                .background(Color.primary.opacity(0.08))
                .clipShape(Capsule())
            }
            .frame(height: 8)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: m.used)
            VStack(spacing: 6) {
                StatRow(title: L("Uygulama belleği", "App memory"), value: WidgetFormat.bytes(m.app), tint: .blue)
                StatRow(title: L("Kablolu bellek", "Wired"), value: WidgetFormat.bytes(m.wired), tint: .orange)
                StatRow(title: L("Sıkıştırılmış", "Compressed"), value: WidgetFormat.bytes(m.compressed), tint: .purple)
                StatRow(title: L("Önbellek dosyaları", "Cached files"), value: WidgetFormat.bytes(m.cached))
                StatRow(title: L("Kullanılan takas", "Swap used"), value: WidgetFormat.bytes(m.swapUsed))
                StatRow(title: L("Bellek baskısı", "Memory pressure"),
                        value: m.pressure >= 4 ? L("Yüksek", "High") : (m.pressure >= 2 ? L("Orta", "Medium") : L("Normal", "Normal")),
                        tint: tint)
            }
            Divider()
            ActivityMonitorButton()
        }
        .padding(14)
        .frame(width: 250)
    }
}
