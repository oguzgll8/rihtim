import AppKit
import SwiftUI

/// Reading widget options with the documented defaults (see `WidgetSpec`).
enum WidgetOptionText {
    static func minutes(_ spec: WidgetSpec) -> Int { Int(spec.options["minutes"] ?? "") ?? 25 }
    static func breakMinutes(_ spec: WidgetSpec) -> Int { Int(spec.options["break"] ?? "") ?? 5 }
    /// Missing = 24-hour clock (the Turkish default).
    static func is24h(_ spec: WidgetSpec) -> Bool { spec.options["24h"] != "0" }
    static func seconds(_ spec: WidgetSpec) -> Bool { spec.options["seconds"] == "1" }

    /// One line under the item name in the Docks tab.
    static func summary(_ spec: WidgetSpec) -> String {
        switch spec.type {
        case .link:
            guard let s = spec.options["url"], let u = URL(string: s) else { return L("Adres yok — ayarlardan ekle", "No address — set one in options") }
            return u.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? s
        case .weather:
            let c = spec.options["city"] ?? ""
            return c.isEmpty ? L("Şehir seçilmedi — ayarlardan ekle", "No city — set one in options") : c
        case .timer:
            let b = breakMinutes(spec)
            return L("\(minutes(spec)) dk", "\(minutes(spec)) min")
                + (b > 0 ? L(" · mola \(b) dk", " · \(b) min break") : "")
        case .clock:
            return (is24h(spec) ? L("24 saat", "24-hour") : L("12 saat", "12-hour"))
                + (seconds(spec) ? L(" · saniyeli", " · with seconds") : "")
        default:
            return spec.type.blurb
        }
    }
}

/// Popover for a widget item's options. Text fields save on Return / "Kaydet"; toggles and steppers save at once.
struct WidgetOptionsEditor: View {
    @EnvironmentObject var m: SettingsModel
    let dockID: UUID
    let itemID: UUID
    @State private var text = ""
    @State private var invalid = false
    @State private var saved = false

    private var spec: WidgetSpec? { m.dock(dockID)?.items.first { $0.id == itemID }?.widget }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let spec {
                HStack(spacing: 10) {
                    LibraryTile(entry: .widget(spec.type), size: 26)
                    Text(spec.type.title).font(.headline)
                }
                switch spec.type {
                case .link: textEditor(spec, label: L("Web adresi", "Web address"), prompt: "apple.com", key: "url")
                case .weather: textEditor(spec, label: L("Şehir", "City"), prompt: L("İstanbul", "London"), key: "city")
                case .timer: timerEditor(spec)
                case .clock: clockEditor(spec)
                default: Text(spec.type.blurb).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .onAppear { text = spec?.options[spec?.type == .link ? "url" : "city"] ?? "" }
    }

    @ViewBuilder private func textEditor(_ spec: WidgetSpec, label: String, prompt: String, key: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("", text: $text, prompt: Text(prompt))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commit(spec.type) }
                    .onChange(of: text) { _, _ in invalid = false; saved = false }
                Button(L("Kaydet", "Save")) { commit(spec.type) }
            }
            if invalid {
                Label(spec.type == .link ? L("Bu bir web adresine benzemiyor. Örnek: apple.com", "That doesn't look like a web address. Example: apple.com")
                                         : L("Bir şehir adı yaz.", "Type a city name."),
                      systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.red)
            } else if saved {
                Label(L("Kaydedildi", "Saved"), systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
            } else if spec.type == .link {
                Text(L("“https://” yazmana gerek yok.", "No need to type “https://”."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L("Konum izni gerekmez.", "No location access needed."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func timerEditor(_ spec: WidgetSpec) -> some View {
        let work = WidgetOptionText.minutes(spec), rest = WidgetOptionText.breakMinutes(spec)
        Stepper(value: Binding(get: { work }, set: { set(["minutes": String($0)]) }), in: 1...180) {
            LabeledContent(L("Çalışma", "Focus"), value: L("\(work) dk", "\(work) min"))
        }
        Stepper(value: Binding(get: { rest }, set: { set(["break": String($0)]) }), in: 0...60) {
            LabeledContent(L("Mola", "Break"), value: rest == 0 ? L("Yok", "None") : L("\(rest) dk", "\(rest) min"))
        }
        Text(L("Bitince kısa bir ses çalar.", "A short chime plays when it ends."))
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private func clockEditor(_ spec: WidgetSpec) -> some View {
        Toggle(L("24 saat biçimi", "24-hour time"),
               isOn: Binding(get: { WidgetOptionText.is24h(spec) }, set: { set(["24h": $0 ? "1" : "0"]) }))
        Toggle(L("Saniyeleri göster", "Show seconds"),
               isOn: Binding(get: { WidgetOptionText.seconds(spec) }, set: { set(["seconds": $0 ? "1" : "0"]) }))
    }

    private func commit(_ type: WidgetType) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if type == .link {
            guard let url = WidgetActions.normalizedLink(t) else { invalid = true; NSSound.beep(); return }
            text = url
            set(["url": url])
        } else {
            guard !t.isEmpty else { invalid = true; NSSound.beep(); return }
            // A new city: drop the cached coordinates so the widget looks the city up again.
            set(["city": t, "lat": nil, "lon": nil])
        }
        saved = true
    }

    /// nil removes the key.
    private func set(_ values: [String: String?]) {
        ConfigStore.shared.updateDock(dockID) { d in
            guard let i = d.items.firstIndex(where: { $0.id == itemID }) else { return }
            for (k, v) in values { d.items[i].widget?.options[k] = v }
        }
    }
}
