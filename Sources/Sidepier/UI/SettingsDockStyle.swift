import AppKit
import SwiftUI

/// "Görünüm" section of a dock: every row follows the global setting until it's changed here.
struct DockStyleSection: View {
    @EnvironmentObject var m: SettingsModel
    let dockID: UUID

    private var dock: DockDef { m.dock(dockID) ?? DockDef(name: "") }
    private var style: DockStyle { dock.style }

    private func bind<T: Equatable>(_ kp: WritableKeyPath<DockDef, T?>) -> Binding<T?> {
        m.bindDockSmooth(dockID, kp, fallback: nil)
    }

    private func clear<T: Equatable>(_ kp: WritableKeyPath<DockDef, T?>) -> () -> Void {
        { m.flush(); m.bindDock(dockID, kp, fallback: nil).wrappedValue = nil }
    }

    var body: some View {
        Section {
            DockStylePreview(dock: dock)
            Picker(L("Arka plan", "Background"), selection: m.bindDock(dockID, \.style.background, fallback: nil)) {
                Text(L("Genel ayar (\(BackgroundStylePicker.name(m.settings.background)))",
                       "Global setting (\(BackgroundStylePicker.name(m.settings.background)))")).tag(Sidepier.BackgroundStyle?.none)
                Divider()
                ForEach(Sidepier.BackgroundStyle.allCases, id: \.self) { Text(BackgroundStylePicker.name($0)).tag(Sidepier.BackgroundStyle?.some($0)) }
            }
            .settingAnchor("dockBackground")

            row(L("Renk", "Colour"), overridden: style.tint != nil, reset: clear(\.style.tint)) {
                Draft(bind(\.style.tint)) { tint in
                    ColorPicker(L("Renk", "Colour"), selection: Binding(
                        get: { Color(nsColor: Theme.color(hex: tint.wrappedValue) ?? .white) },
                        set: { c in if let hex = Theme.hex(NSColor(c)) { tint.wrappedValue = hex } }),
                        supportsOpacity: false)
                        .labelsHidden()
                }
            }
            .settingAnchor("tint")

            row(L("Dolgu opaklığı", "Fill opacity"), overridden: style.opacity != nil, reset: clear(\.style.opacity)) {
                slider(L("Dolgu opaklığı", "Fill opacity"), bind(\.style.opacity),
                       shown: Double(Theme.fillOpacity(for: style)), in: 0...1, step: 0.01) { L("%\(Int(($0 * 100).rounded()))", "\(Int(($0 * 100).rounded()))%") }
            }
            .settingAnchor("opacity")

            row(L("Köşe yuvarlaklığı", "Corner radius"), overridden: style.cornerRadius != nil, reset: clear(\.style.cornerRadius)) {
                slider(L("Köşe yuvarlaklığı", "Corner radius"), bind(\.style.cornerRadius),
                       shown: Double(Theme.cornerRadius(for: style)), in: SettingsRange.cornerRadius, step: 1) { "\(Int($0)) pt" }
            }
            .settingAnchor("corner")
        } header: {
            HStack {
                Text(L("Bu dock'un görünümü", "This dock's look"))
                Spacer()
                Button(L("Tümü genel ayarı kullansın", "Use global settings")) {
                    m.flush()
                    ConfigStore.shared.updateDock(dockID) { $0.style = DockStyle() }
                }
                .buttonStyle(.link)
                .font(.caption)
                .disabled(style == DockStyle())
            }
        }
    }

    /// Title, "Genel ayar" or the revert button, control.
    private func row(_ title: String, overridden: Bool, reset: @escaping () -> Void, @ViewBuilder control: () -> some View) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                control()
                Button(action: reset) { Image(systemName: "arrow.uturn.backward.circle") }
                    .buttonStyle(.borderless)
                    .opacity(overridden ? 1 : 0)
                    .disabled(!overridden)
                    .help(L("Genel ayarı kullan", "Use the global setting"))
                    .accessibilityLabel(L("\(title): genel ayarı kullan", "\(title): use the global setting"))
                    .accessibilityHidden(!overridden)
            }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(overridden ? L("Bu dock'a özel", "Only this dock") : L("Genel ayar", "Global setting"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func slider(_ title: String, _ value: Binding<Double?>, shown: Double, in range: ClosedRange<Double>, step: Double,
                        text: @escaping (Double) -> String) -> some View {
        Draft(value) { value in
            let now = value.wrappedValue.map { min(max($0, range.lowerBound), range.upperBound) } ?? shown
            HStack(spacing: 8) {
                Slider(value: Binding(get: { now }, set: { v in
                    let v = (v / step).rounded() * step
                    // Laying out the slider can echo the default back; that isn't a choice.
                    if value.wrappedValue != nil || abs(v - now) > step / 2 { value.wrappedValue = v }
                }), in: range)
                    .labelsHidden()
                    .frame(minWidth: 100, maxWidth: 180)
                    .accessibilityLabel(title)
                    .accessibilityValue(text(now))
                Text(text(now))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }
}

/// A real-size slice of the dock with its own icons, over a small wallpaper.
struct DockStylePreview: View {
    @Environment(\.colorScheme) private var scheme
    let dock: DockDef
    @State private var icons: [NSImage] = []

    private static func icons(_ items: [DockItem]) -> [NSImage] {
        let own = items.lazy.filter { !$0.kind.isVirtual && $0.exists }.prefix(4).map(\.icon)
        return own.isEmpty ? [NSWorkspace.shared.icon(for: .folder)] : Array(own)
    }

    var body: some View {
        let size = min(dock.iconSize, 64)
        let shadow = Theme.labelShadow(for: dock.style)
        ZStack {
            MiniWallpaper(dark: scheme == .dark)
            HStack(spacing: 14) {
                ForEach(Array(icons.enumerated()), id: \.offset) { _, icon in
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size)
                }
                Text(L("Etiket", "Label"))
                    .font(Font(Theme.labelFont))
                    .foregroundStyle(Color(nsColor: Theme.labelColor))
                    .shadow(color: shadow == nil ? .clear : .black.opacity(0.55), radius: 1.5, y: 0.5)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(DockLookRepresentable(style: dock.style))
            // The dock's window turns light or dark with its tint; so does this.
            .environment(\.colorScheme, isDark ? .dark : .light)
        }
        .frame(maxWidth: .infinity)
        .frame(height: size + 60)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear { icons = Self.icons(dock.items) }
        .onChange(of: dock.items) { _, items in icons = Self.icons(items) }
        .accessibilityElement()
        .accessibilityLabel(L("Dock görünümü önizlemesi", "Dock look preview"))
    }

    private var isDark: Bool {
        guard let a = Theme.appearance(for: dock.style) else { return scheme == .dark }
        return a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

private struct DockLookRepresentable: NSViewRepresentable {
    let style: DockStyle

    func makeNSView(context: Context) -> ThemeBackgroundView {
        let v = ThemeBackgroundView(role: .dock)
        v.blendingMode = .withinWindow
        v.dockStyle = style
        return v
    }

    func updateNSView(_ v: ThemeBackgroundView, context: Context) { v.dockStyle = style }
}
