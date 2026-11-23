import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    @EnvironmentObject var m: SettingsModel

    var body: some View {
        Form {
            Section {
                Picker(L("Dil", "Language"), selection: m.bind(\.language)) {
                    Text(L("Sistem", "System")).tag(LanguagePref.system)
                    Text("Türkçe").tag(LanguagePref.tr)
                    Text("English").tag(LanguagePref.en)
                }
                Picker(L("Görünüm", "Appearance"), selection: m.bind(\.appearance)) {
                    Text(L("Sistem", "System")).tag(AppearanceMode.system)
                    Text(L("Açık", "Light")).tag(AppearanceMode.light)
                    Text(L("Koyu", "Dark")).tag(AppearanceMode.dark)
                }
                .pickerStyle(.segmented)
            }

            Section(L("Arka plan", "Background")) {
                BackgroundStylePicker(selection: m.bind(\.background))
                    .frame(maxWidth: .infinity)
            }

            Section(L("Dock", "Dock")) {
                Picker(L("Yerleşim", "Layout"), selection: Binding(
                    get: { _ = m.settings.docks; return EdgePreset.current ?? .left },
                    set: { $0.apply() })) {
                    ForEach(EdgePreset.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(L("Etiketleri göster", "Show labels"), isOn: m.bind(\.showLabels))
                Toggle(L("Büyütme", "Magnification"), isOn: m.bind(\.magnification))
                SecondsSlider(title: L("Açılma gecikmesi", "Reveal delay"), value: m.bind(\.revealDelay), range: 0...1)
                SecondsSlider(title: L("Kapanma gecikmesi", "Hide delay"), value: m.bind(\.hideDelay), range: 0...3)
            }

            Section {
                HStack {
                    Text(L("Dock'ları göster/gizle", "Show/hide docks"))
                    Spacer()
                    HotKeyRecorder(hotKey: m.bindHotKey(\.toggleHotKey, other: \.searchHotKey))
                }
                HStack {
                    Text(L("Dosya ara", "Search files"))
                    Spacer()
                    HotKeyRecorder(hotKey: m.bindHotKey(\.searchHotKey, other: \.toggleHotKey))
                }
            } header: {
                Text(L("Kısayollar", "Shortcuts"))
            } footer: {
                Text(L("Kutuya tıkla, sonra tuş birleşimine bas (⌘, ⌥ veya ⌃ ile). Esc vazgeçer.",
                       "Click the box, then press a combination (with ⌘, ⌥ or ⌃). Esc cancels."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle(L("Oturum açılışında başlat", "Open at login"),
                       isOn: Binding(get: { m.launch.on }, set: { m.setLaunchAtLogin($0) }))
                if let err = m.launchError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                } else if let msg = m.launch.message {
                    HStack {
                        Text(msg).font(.callout).foregroundStyle(.secondary)
                        if m.launch.needsApproval {
                            Spacer()
                            Button(L("Giriş Öğeleri'ni aç", "Open Login Items")) {
                                SMAppService.openSystemSettingsLoginItems()
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 600, height: 660)
    }
}

/// "Açılma gecikmesi  ───●───  0,12 sn"
struct SecondsSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: Binding(get: { value }, set: { value = ($0 * 20).rounded() / 20 }), in: range)
                    .frame(width: 220)
                Text(Self.format(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }

    static func format(_ v: Double) -> String {
        let f = NumberFormatter()
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.locale = Locale(identifier: Lang.isTurkish ? "tr_TR" : "en_US")
        return (f.string(from: NSNumber(value: v)) ?? "\(v)") + L(" sn", " s")
    }
}

// MARK: background swatches

struct BackgroundStylePicker: View {
    @Binding var selection: Rihtim.BackgroundStyle

    var body: some View {
        HStack(spacing: 18) {
            ForEach(Rihtim.BackgroundStyle.allCases, id: \.self) { style in
                Button { selection = style } label: {
                    VStack(spacing: 7) {
                        BackgroundSwatch(style: style)
                            .frame(width: 132, height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(selection == style ? Color.accentColor : Color.primary.opacity(0.12),
                                                  lineWidth: selection == style ? 3 : 1)
                            )
                        Text(Self.name(style))
                            .font(.callout)
                            .foregroundStyle(selection == style ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.name(style))
                .accessibilityAddTraits(selection == style ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    static func name(_ s: Rihtim.BackgroundStyle) -> String {
        switch s {
        case .glass: return L("Cam", "Glass")
        case .solid: return L("Düz", "Solid")
        case .clear: return L("Saydam", "Clear")
        }
    }
}

/// A mini wallpaper with a small dock on its left edge, drawn with the real theme background.
struct BackgroundSwatch: View {
    let style: Rihtim.BackgroundStyle
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .leading) {
            MiniWallpaper(dark: scheme == .dark)
            ZStack {
                ThemeBackgroundRepresentable(style: style)
                VStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { _ in
                        Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 18, height: 18)
                    }
                }
            }
            .frame(width: 30, height: 70)
            .padding(.leading, 6)
        }
    }
}

struct MiniWallpaper: View {
    let dark: Bool
    var body: some View {
        ZStack {
            LinearGradient(colors: dark ? [Color(red: 0.08, green: 0.13, blue: 0.30), Color(red: 0.20, green: 0.10, blue: 0.32)]
                                        : [Color(red: 0.36, green: 0.70, blue: 0.95), Color(red: 0.70, green: 0.55, blue: 0.92)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(dark ? Color(red: 0.10, green: 0.55, blue: 0.65) : Color(red: 1.0, green: 0.78, blue: 0.45))
                .frame(width: 60).offset(x: -34, y: -26).blur(radius: 6)
            Circle().fill(dark ? Color(red: 0.55, green: 0.20, blue: 0.50) : Color(red: 0.25, green: 0.85, blue: 0.75))
                .frame(width: 70).offset(x: 40, y: 30).blur(radius: 8)
        }
    }
}

struct ThemeBackgroundRepresentable: NSViewRepresentable {
    let style: Rihtim.BackgroundStyle
    var role: ThemeBackgroundView.Role = .dock
    var cornerRadius: CGFloat = 9

    func makeNSView(context: Context) -> ThemeBackgroundView {
        let v = ThemeBackgroundView(role: role)
        v.blendingMode = .withinWindow
        v.cornerRadius = cornerRadius
        v.styleOverride = style
        return v
    }

    func updateNSView(_ v: ThemeBackgroundView, context: Context) {
        if v.styleOverride != style { v.styleOverride = style }
    }
}
