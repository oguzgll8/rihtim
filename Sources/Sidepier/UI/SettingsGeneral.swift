import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    @EnvironmentObject var m: SettingsModel

    var body: some View {
        SettingsPage {
            Section {
                Picker(L("Dil", "Language"), selection: m.bind(\.language)) {
                    Text(L("Sistem", "System")).tag(LanguagePref.system)
                    Text("Türkçe").tag(LanguagePref.tr)
                    Text("English").tag(LanguagePref.en)
                }
                .settingAnchor("language")
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(L("Oturum açılışında başlat", "Open at login"),
                           isOn: Binding(get: { m.launch.on }, set: { m.setLaunchAtLogin($0) }))
                    if let err = m.launchError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange)
                    } else if let msg = m.launch.message {
                        HStack {
                            Text(msg).font(.caption).foregroundStyle(.secondary)
                            if m.launch.needsApproval {
                                Spacer()
                                Button(L("Giriş Öğeleri'ni aç", "Open Login Items")) {
                                    SMAppService.openSystemSettingsLoginItems()
                                }
                            }
                        }
                    }
                }
                .settingAnchor("login")
            }

            Section {
                LabeledContent(L("Yerleşim", "Layout")) {
                    EdgeLayoutPicker(enabled: Set(m.settings.docks.filter(\.enabled).map(\.edge)))
                }
                .settingAnchor("layout")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Birden fazla kenar seçebilirsin; dock'u olmayan kenara boş bir dock eklenir. En az bir kenar açık kalır.",
                           "Pick one or more edges; an edge without a dock gets an empty one. At least one edge stays on."))
                        .foregroundStyle(.secondary)
                    if DockManager.shared.stageManagerOn && m.settings.docks.contains(where: { $0.enabled && $0.edge == .left }) {
                        Label(L("Sahne Yöneticisi açık: sol kenardaki dock, uygulama şeridiyle çakışabilir. Sağ kenarı da deneyebilirsin.",
                                "Stage Manager is on: a left-edge dock can overlap its app strip. Try the right edge too."),
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section(L("Davranış", "Behaviour")) {
                Draft(m.bindSmooth(\.revealDelay)) { SecondsSlider(title: L("Açılma gecikmesi", "Reveal delay"), value: $0, range: SettingsRange.revealDelay) }
                    .settingAnchor("revealDelay")
                Draft(m.bindSmooth(\.hideDelay)) { SecondsSlider(title: L("Kapanma gecikmesi", "Hide delay"), value: $0, range: SettingsRange.hideDelay) }
                    .settingAnchor("hideDelay")
                Picker(L("Hareket hızı", "Animation speed"), selection: m.bind(\.motionSpeed)) {
                    Text(L("Hızlı", "Fast")).tag(MotionSpeed.fast)
                    Text(L("Standart", "Standard")).tag(MotionSpeed.standard)
                    Text(L("Yavaş", "Slow")).tag(MotionSpeed.slow)
                }
                .pickerStyle(.segmented)
                .settingAnchor("motion")
                Toggle(isOn: m.bind(\.showBadges)) {
                    SettingLabel(title: L("Uygulama rozetleri (deneysel)", "App badges (experimental)"),
                                 detail: L("Okunmamış sayısı gibi küçük işaretler. İzin istemez; her uygulamada çalışmayabilir.",
                                           "Small counts like unread messages. No permission needed; may not work for every app."))
                }
                .settingAnchor("badges")
            }

            Section {
                LabeledContent {
                    Button(L("Rafı temizle", "Clear Shelf")) { ShelfController.shared.clearAll() }
                        .disabled(m.settings.shelfPaths.isEmpty)
                } label: {
                    SettingLabel(title: L("Raf", "Shelf"),
                                 detail: m.settings.shelfPaths.isEmpty
                                    ? L("Şu an boş.", "Empty right now.")
                                    : L("\(m.settings.shelfPaths.count) dosya duruyor. Temizlemek dosyaları silmez, yalnız raftan kaldırır.",
                                        "Holds \(m.settings.shelfPaths.count) files. Clearing never deletes them, it only takes them off the shelf."))
                }
                .settingAnchor("shelf")
            }

            ResetSection(part: .general)
        }
    }
}

struct AppearanceSettingsView: View {
    @EnvironmentObject var m: SettingsModel

    var body: some View {
        SettingsPage {
            Section {
                Picker(L("Tema", "Theme"), selection: m.bind(\.appearance)) {
                    Text(L("Sistem", "System")).tag(AppearanceMode.system)
                    Text(L("Açık", "Light")).tag(AppearanceMode.light)
                    Text(L("Koyu", "Dark")).tag(AppearanceMode.dark)
                }
                .pickerStyle(.segmented)
                .settingAnchor("theme")
            }

            Section {
                BackgroundStylePicker(selection: m.bind(\.background))
                    .frame(maxWidth: .infinity)
                    .settingAnchor("background")
            } header: {
                Text(L("Arka plan", "Background"))
            } footer: {
                HStack {
                    Text(L("Bir dock'a ayrı arka plan, renk ya da köşe vermek için:", "To give one dock its own background, colour or corners:"))
                        .foregroundStyle(.secondary)
                    Button(L("Dock görünümünü aç", "Open dock look")) { m.open(.docks, focus: "dockBackground") }
                        .buttonStyle(.link)
                    Spacer(minLength: 0)
                }
                .font(.caption)
            }

            Section(L("Simgeler", "Icons")) {
                Toggle(L("Etiketleri göster", "Show labels"), isOn: m.bind(\.showLabels))
                    .settingAnchor("labels")
                Toggle(isOn: m.bind(\.magnification)) {
                    SettingLabel(title: L("Büyütme", "Magnification"),
                                 detail: L("Fare üzerindeyken simgeler büyür.", "Icons grow under the pointer."))
                }
                .settingAnchor("magnification")
            }

            ResetSection(part: .appearance)
        }
    }
}

struct ShortcutsSettingsView: View {
    @EnvironmentObject var m: SettingsModel

    var body: some View {
        SettingsPage {
            Section {
                HotKeyRow(action: .toggle).settingAnchor("toggle")
                HotKeyRow(action: .search).settingAnchor("search")
                HotKeyRow(action: .profile).settingAnchor("profile")
            } footer: {
                Text(L("Kutuya tıkla, sonra tuş birleşimine bas (⌘, ⌥ veya ⌃ ile). Esc vazgeçer, ⌫ kısayolu kaldırır. Kısayollar her uygulamada çalışır.",
                       "Click the box, then press a combination (with ⌘, ⌥ or ⌃). Esc cancels, ⌫ removes the shortcut. Shortcuts work in every app."))
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                Picker(selection: Binding(
                    get: { Self.autoHideChoices.min { abs($0 - m.settings.hotKeyAutoHideAfter) < abs($1 - m.settings.hotKeyAutoHideAfter) } ?? 4 },
                    set: { v in ConfigStore.shared.update { $0.hotKeyAutoHideAfter = v } })) {
                    Text(L("Kapalı", "Never")).tag(0.0)
                    ForEach(Self.autoHideChoices.dropFirst(), id: \.self) { v in
                        Text(L("\(Int(v)) sn sonra", "After \(Int(v)) s")).tag(v)
                    }
                } label: {
                    SettingLabel(title: L("Kısayolla açılan dock saklansın", "Hide a dock opened by shortcut"),
                                 detail: L("Fareyle uğramazsan bu süre sonunda kendiliğinden saklanır.",
                                           "It hides by itself after this time if the pointer never visits it."))
                }
                .settingAnchor("autoHideAfter")
            }

            Section {
                ForEach(Self.dockKeys, id: \.keys) { k in
                    LabeledContent(k.what) { Text(k.keys).foregroundStyle(.secondary) }
                }
            } header: {
                Text(L("Kısayolla açılan dock'ta", "In a dock opened by shortcut")).settingAnchor("dockKeys")
            }

            ResetSection(part: .shortcuts)
        }
    }

    private static var dockKeys: [(what: String, keys: String)] {
        [(L("Öğeler arasında gez", "Move between items"), L("Ok tuşları", "Arrow keys")),
         (L("Ada atla", "Jump to a name"), L("Adın ilk harfi", "Its first letter")),
         (L("Aç", "Open"), L("↩ ya da Boşluk", "↩ or Space")),
         (L("Dock'tan kaldır", "Remove from dock"), "⌫"),
         (L("Kaldırmayı geri al", "Undo removal"), "⌘Z"),
         (L("Sonraki dock", "Next dock"), "⇥"),
         (L("Kapat", "Close"), "Esc")]
    }

    static let autoHideChoices: [Double] = [0, 2, 4, 8]
}

/// One shortcut: title, recorder, and what's wrong with it (taken, shared, or hijacks a common key).
struct HotKeyRow: View {
    @EnvironmentObject var m: SettingsModel
    let action: HotKeyAction

    private var warning: String? {
        if let r = m.refusedHotKey, r.action == action {
            let key = HotKeyFormat.string(r.key)
            return L("\(key) zaten “\(r.owner.title)” için kullanılıyor. Başka bir birleşim seç.",
                     "\(key) is already used for “\(r.owner.title)”. Pick another combination.")
        }
        guard let hk = m.settings[keyPath: action.keyPath] else { return nil }
        if let other = HotKeyAction.allCases.first(where: { $0 != action && m.settings[keyPath: $0.keyPath] == hk }) {
            return L("“\(other.title)” ile aynı; yalnız biri çalışır.", "Same as “\(other.title)”; only one of them works.")
        }
        if hk.modifiers == HotKeyFormat.cmd, !HotKeyFormat.functionKeys.contains(Int(hk.keyCode)) {
            let key = HotKeyFormat.string(hk)
            return L("\(key) artık diğer uygulamalarda çalışmaz. ⌥ ya da ⌃ eklemek daha güvenli.",
                     "\(key) no longer reaches other apps. Adding ⌥ or ⌃ is safer.")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(action.title)
                Spacer()
                HotKeyRecorder(hotKey: m.bindHotKey(action), title: action.title)
            }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Sol / Sağ / Üst / Alt as checkable screen glyphs. The last enabled edge can't be turned off.
struct EdgeLayoutPicker: View {
    let enabled: Set<DockEdge>

    var body: some View {
        HStack(spacing: 8) {
            ForEach([DockEdge.left, .right, .top, .bottom], id: \.self) { e in
                let on = enabled.contains(e)
                let locked = on && enabled.count == 1
                // The last edge stays clickable-looking (a faded "Sol" would read as off): it just beeps.
                Button { if locked { NSSound.beep() } else { EdgeLayout.set(e, on: !on) } } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            EdgeGlyph(edge: e, selected: on)
                                .frame(width: 44, height: 30)
                                .padding(5)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 13, weight: .semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(on ? Color.white : Color.secondary.opacity(0.6),
                                                 on ? Color.accentColor : Color.clear)
                                .background(Circle().fill(Color(nsColor: .controlBackgroundColor)).padding(1))
                        }
                        Text(EdgeLayout.title(e))
                            .font(.caption)
                            .foregroundStyle(on ? Color.primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(locked ? L("En az bir kenar açık kalmalı.", "At least one edge must stay on.")
                             : (on ? L("\(EdgeLayout.title(e)) kenardaki dock'u kapat", "Turn off the \(EdgeLayout.title(e).lowercased()) dock")
                                   : L("\(EdgeLayout.title(e)) kenara dock aç", "Turn on a dock on the \(EdgeLayout.title(e).lowercased()) edge")))
                .accessibilityLabel(EdgeLayout.title(e))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityHint(locked ? L("En az bir kenar açık kalmalı.", "At least one edge must stay on.") : "")
            }
        }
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
                    .labelsHidden()
                    .frame(minWidth: 120, maxWidth: 220)
                    .accessibilityLabel(title)
                    .accessibilityValue(Self.format(value))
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
    @Binding var selection: Sidepier.BackgroundStyle

    var body: some View {
        HStack(spacing: 18) {
            ForEach(Sidepier.BackgroundStyle.allCases, id: \.self) { style in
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

    static func name(_ s: Sidepier.BackgroundStyle) -> String {
        switch s {
        case .glass: return L("Cam", "Glass")
        case .solid: return L("Düz", "Solid")
        case .clear: return L("Saydam", "Clear")
        }
    }
}

/// A mini wallpaper with a small dock on its left edge, drawn with the real theme background.
struct BackgroundSwatch: View {
    let style: Sidepier.BackgroundStyle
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
    let style: Sidepier.BackgroundStyle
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
