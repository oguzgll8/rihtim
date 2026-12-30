import AppKit
import SwiftUI

/// One searchable setting. `id` is the anchor its row carries (`.settingAnchor(id)`).
struct SettingsEntry: Identifiable {
    let tab: SettingsTab
    let anchor: String
    let title: String
    /// Extra words people may type, both languages.
    let words: String
    var dockID: UUID?

    var id: String { "\(tab.rawValue).\(anchor).\(dockID?.uuidString ?? "")" }

    static func all(_ s: AppSettings) -> [SettingsEntry] {
        func e(_ tab: SettingsTab, _ anchor: String, _ tr: String, _ en: String, _ words: String = "") -> SettingsEntry {
            SettingsEntry(tab: tab, anchor: anchor, title: L(tr, en), words: "\(tr) \(en) \(words)")
        }
        var out = [
            e(.general, "language", "Dil", "Language", "türkçe english ingilizce"),
            e(.general, "login", "Oturum açılışında başlat", "Open at login", "başlangıç otomatik startup launch"),
            e(.general, "layout", "Yerleşim", "Layout", "kenar sol sağ üst alt edge left right top bottom"),
            e(.general, "revealDelay", "Açılma gecikmesi", "Reveal delay", "süre saniye hız time"),
            e(.general, "hideDelay", "Kapanma gecikmesi", "Hide delay", "süre saniye gizlenme time"),
            e(.general, "motion", "Hareket hızı", "Animation speed", "animasyon hızlı yavaş fast slow"),
            e(.general, "badges", "Uygulama rozetleri", "App badges", "bildirim okunmamış sayı notification unread"),
            e(.general, "shelf", "Raf", "Shelf", "temizle geçici clear"),
            e(.appearance, "theme", "Tema", "Theme", "açık koyu karanlık light dark"),
            e(.appearance, "background", "Arka plan", "Background", "cam düz saydam glass solid clear"),
            e(.appearance, "labels", "Etiketleri göster", "Show labels", "ad isim yazı name"),
            e(.appearance, "magnification", "Büyütme", "Magnification", "zoom"),
            e(.docks, "name", "Dock adı", "Dock name", "isim"),
            e(.docks, "enabled", "Dock'u aç ya da kapat", "Turn a dock on or off", "etkin enabled"),
            e(.docks, "edge", "Kenar", "Edge", "sol sağ üst alt taşı left right top bottom move"),
            e(.docks, "screen", "Ekran", "Display", "monitör monitor screen"),
            e(.docks, "position", "Kenar boyunca konum", "Position along edge", "ortala hizala align"),
            e(.docks, "iconSize", "Simge boyutu", "Icon size", "büyük küçük ikon"),
            e(.docks, "autoHide", "Otomatik gizle", "Automatically hide", "sabit göster"),
            e(.docks, "fullscreen", "Tam ekranda gizle", "Hide in full screen", "fullscreen"),
            e(.docks, "dockBackground", "Dock arka planı", "Dock background", "cam düz saydam glass solid clear"),
            e(.docks, "tint", "Dock rengi", "Dock colour", "renk color tint"),
            e(.docks, "opacity", "Dolgu opaklığı", "Fill opacity", "saydamlık transparency"),
            e(.docks, "corner", "Köşe yuvarlaklığı", "Corner radius", "yuvarlak köşe round"),
            e(.docks, "items", "Dock öğeleri", "Dock items", "klasör dosya uygulama ayırıcı ekle folder file app separator add"),
            e(.widgets, "", "Eklenti ekle", "Add a widget", "müzik saat hava takvim pil işlemci bellek pomodoro bağlantı music clock weather calendar battery cpu memory link"),
            e(.widgets, "", "Uygulama grubu", "App group", "klasör birleştir"),
            e(.profiles, "profiles", "Profiller", "Profiles", "iş ev work home geçiş switch"),
            e(.profiles, "newProfile", "Yeni profil", "New profile", "oluştur create"),
            e(.shortcuts, "toggle", "Dock'ları göster/gizle kısayolu", "Show/hide docks shortcut", "tuş klavye keyboard hotkey"),
            e(.shortcuts, "search", "Dosya ara kısayolu", "Search files shortcut", "tuş klavye keyboard hotkey"),
            e(.shortcuts, "profile", "Profil değiştirme kısayolu", "Switch profile shortcut", "tuş klavye keyboard hotkey"),
            e(.shortcuts, "autoHideAfter", "Kısayolla açılan dock saklansın", "Hide a dock opened by shortcut", "süre saniye time"),
            e(.shortcuts, "dockKeys", "Dock'u klavyeyle kullan", "Use the dock from the keyboard", "ok tuşları geri al arrow keys undo"),
            e(.desktop, "hideIcons", "Masaüstü simgelerini gizle", "Hide desktop icons", "finder temiz clean"),
            e(.desktop, "moveDrops", "Masaüstünden sürükleyince taşı", "Move items dragged from the Desktop", "rıhtım klasörü folder"),
            e(.desktop, "store", "\(DesktopTidy.storeName) klasörü", "\(DesktopTidy.storeName) folder", "taşınanlar moved"),
            e(.backup, "export", "Ayarları dışa aktar", "Export settings", "yedek backup kaydet save"),
            e(.backup, "import", "Ayarları içe aktar", "Import settings", "geri yükle restore"),
            e(.backup, "auto", "Otomatik yedekler", "Automatic backups", "geri yükle restore"),
            e(.backup, "reset", "Varsayılana döndür", "Reset to defaults", "sıfırla"),
            e(.about, "", "Sürüm", "Version", "hakkında about lisans license"),
        ]
        out += s.docks.map { d in
            SettingsEntry(tab: .docks, anchor: "name", title: d.name.isEmpty ? "Dock" : d.name, words: d.name + " dock", dockID: d.id)
        }
        return out
    }

    /// Case, accents and the Turkish dotless ı don't matter.
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US")).replacingOccurrences(of: "ı", with: "i")
    }

    /// Every typed word must start a word of the entry. Title matches come first.
    static func search(_ text: String, in s: AppSettings) -> [SettingsEntry] {
        func words(_ t: String) -> [Substring] { fold(t).split { !$0.isLetter && !$0.isNumber } }
        let typed = words(text)
        guard !typed.isEmpty else { return [] }
        func matches(_ t: String) -> Bool {
            let have = words(t)
            return typed.allSatisfy { w in have.contains { $0.hasPrefix(w) } }
        }
        let hits = all(s).filter { matches($0.words + " " + $0.tab.title) }
        return hits.filter { matches($0.title) } + hits.filter { !matches($0.title) }
    }
}

struct SettingsSidebar: View {
    @EnvironmentObject var m: SettingsModel
    @State private var query = ""
    @State private var picked: String?
    @State private var focusRequest = 0

    private var results: [SettingsEntry] { SettingsEntry.search(query, in: m.settings) }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            SettingsSearchField(text: $query, focusRequest: focusRequest, move: movePick, open: openPick)
                .frame(height: 28)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
                .background {
                    Button("") { focusRequest += 1 }
                        .keyboardShortcut("f")
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            if searching { resultList } else { tabList }
        }
        .onChange(of: query) { _, _ in picked = results.first?.id }
        #if DEV
        .onAppear { if let q = SettingsSelfTest.query { query = q } }
        #endif
    }

    private var tabList: some View {
        List(selection: Binding(get: { m.tab }, set: { t in if let t { m.open(t) } })) {
            ForEach(SettingsTab.allCases) { t in
                HStack(spacing: 8) {
                    TabTile(tab: t)
                    Text(t.title).lineLimit(1)
                }
                .padding(.vertical, 1)
                .accessibilityElement(children: .combine)
                .tag(t)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private var resultList: some View {
        if results.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 22)).foregroundStyle(.tertiary)
                Text(L("Sonuç yok", "No results")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: Binding(get: { picked }, set: { id in picked = id; openPick() })) {
                ForEach(results) { r in
                    HStack(spacing: 8) {
                        TabTile(tab: r.tab)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(r.title).lineLimit(2)
                            Text(r.tab.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .tag(r.id)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
    }

    private func movePick(_ delta: Int) {
        let list = results
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == picked } ?? -1
        picked = list[min(max(i + delta, 0), list.count - 1)].id
    }

    private func openPick() {
        guard let r = results.first(where: { $0.id == picked }) else { return }
        if let id = r.dockID { m.selectedDockID = id }
        m.open(r.tab, focus: r.anchor.isEmpty ? nil : r.anchor)
    }
}

/// Coloured symbol tile, like the System Settings sidebar.
struct TabTile: View {
    let tab: SettingsTab
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(tab.color.gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: tab.symbol).font(.system(size: size * 0.55, weight: .medium)).foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

/// Native search field: ↓ ↑ move through the results, Return opens, Esc clears.
struct SettingsSearchField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: Int
    let move: (Int) -> Void
    let open: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.delegate = context.coordinator
        f.setAccessibilityLabel(L("Ayarlarda ara", "Search settings"))
        return f
    }

    func updateNSView(_ f: NSSearchField, context: Context) {
        context.coordinator.parent = self
        f.placeholderString = L("Ara", "Search")
        if f.stringValue != text { f.stringValue = text }
        if context.coordinator.seenRequest != focusRequest {
            context.coordinator.seenRequest = focusRequest
            f.window?.makeFirstResponder(f)
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SettingsSearchField
        var seenRequest = 0
        init(_ p: SettingsSearchField) { parent = p }

        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSSearchField { parent.text = f.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.insertNewline(_:)): parent.open()
            default: return false
            }
            return true
        }
    }
}

// MARK: pages

/// A grouped form that scrolls to and flashes the setting picked in the search field.
struct SettingsPage<Content: View>: View {
    @EnvironmentObject var m: SettingsModel
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { p in
            Form { content }
                .formStyle(.grouped)
                .onAppear { DispatchQueue.main.async { reveal(p) } }
                .onChange(of: m.focus) { _, _ in reveal(p) }
        }
    }

    private func reveal(_ p: ScrollViewProxy) {
        guard let id = m.focus else { return }
        p.scrollTo(id, anchor: .center)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { if m.focus == id { m.focus = nil } }
    }
}

private struct SettingAnchor: ViewModifier {
    @EnvironmentObject var m: SettingsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(m.focus == id ? 0.22 : 0))
                    .padding(.horizontal, -6)
                    .padding(.vertical, -4)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: m.focus)
            )
            .id(id)
    }
}

extension View {
    func settingAnchor(_ id: String) -> some View { modifier(SettingAnchor(id: id)) }
}

/// Title with a smaller explanation under it, for toggles and rows.
struct SettingLabel: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
