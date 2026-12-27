import AppKit
import SwiftUI

struct ProfilesSettingsView: View {
    @EnvironmentObject var m: SettingsModel
    @State private var creating = false

    var body: some View {
        SettingsPage {
            Section {
                if m.settings.profiles.isEmpty {
                    VStack(spacing: 8) {
                        TabTile(tab: .profiles, size: 40)
                        Text(L("Her iş için ayrı dock'lar", "Different docks for different work")).font(.headline)
                        Text(L("“İş” ve “Ev” gibi profiller oluştur; tek tıkla ya da kısayolla aralarında geç. Şu anki dock'ların ilk profil olarak saklanır.",
                               "Create profiles like “Work” and “Home” and switch between them with a click or a shortcut. Your current docks are kept as the first profile."))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                ForEach(m.settings.profiles) { ProfileRow(profile: $0) }
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Text(L("Profil, dock'ları ve öğelerini saklar. Tema ve kısayollar hepsinde ortaktır.",
                           "A profile keeps its docks and their items. Theme and shortcuts are shared."))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("Yeni profil…", "New Profile…")) { creating = true }
                        .settingAnchor("newProfile")
                }
                .padding(.top, 4)
            }
            .settingAnchor("profiles")

            Section {
                HotKeyRow(action: .profile)
            }
        }
        .sheet(isPresented: $creating) { NewProfileSheet() }
    }
}

struct ProfileRow: View {
    @EnvironmentObject var m: SettingsModel
    let profile: DockProfile
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var active: Bool { profile.id == m.settings.activeProfileID }

    private var summary: String {
        let docks = active ? m.settings.docks : profile.docks
        let items = docks.reduce(0) { $0 + $1.items.count }
        return L("\(docks.count) dock · \(items) öğe", "\(docks.count) docks · \(items) items")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                if editing {
                    TextField(L("Profil adı", "Profile name"), text: $draft)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit(commitRename)
                        .onExitCommand { editing = false }
                        .onChange(of: focused) { _, f in if !f { commitRename() } }
                } else {
                    Text(profile.name).lineLimit(1)
                }
                Text(active ? L("Etkin · ", "Active · ") + summary : summary)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !active { Button(L("Geç", "Switch")) { ProfileActions.switchTo(profile.id) } }
            Button(action: beginRename) { Image(systemName: "pencil").foregroundStyle(.secondary) }
                .buttonStyle(.borderless)
                .help(L("Yeniden adlandır", "Rename"))
                .accessibilityLabel(L("\(profile.name) profilini yeniden adlandır", "Rename profile \(profile.name)"))
            Button { ProfileActions.delete(profile) } label: { Image(systemName: "trash").foregroundStyle(.secondary) }
                .buttonStyle(.borderless)
                .disabled(active)
                .help(active ? L("Etkin profil silinemez; önce başka bir profile geç.", "The active profile can't be deleted; switch to another one first.")
                             : L("Profili sil", "Delete profile"))
                .accessibilityLabel(L("\(profile.name) profilini sil", "Delete profile \(profile.name)"))
        }
        .padding(.vertical, 1)
    }

    private func beginRename() {
        draft = profile.name
        editing = true
        DispatchQueue.main.async { focused = true }
    }

    private func commitRename() {
        guard editing else { return }
        editing = false
        ProfileActions.rename(profile.id, to: draft)
    }
}

struct NewProfileSheet: View {
    @EnvironmentObject var m: SettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var currentName = L("Ana", "Main")
    @State private var copy = true

    private var first: Bool { m.settings.profiles.isEmpty }
    private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var taken: Bool {
        let n = trimmed(name)
        return m.settings.profiles.contains { $0.name == n } || (first && n == trimmed(currentName))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                TabTile(tab: .profiles, size: 32)
                Text(L("Yeni profil", "New Profile")).font(.system(size: 15, weight: .semibold))
            }
            Form {
                TextField(L("Ad", "Name"), text: $name, prompt: Text(L("Örneğin: İş", "e.g. Work")))
                if first {
                    TextField(L("Şu anki dock'ların adı", "Name for your current docks"), text: $currentName)
                }
                Picker(L("Başlangıç", "Start with"), selection: $copy) {
                    Text(L("Şu anki dock'ların kopyası", "A copy of the current docks")).tag(true)
                    Text(L("Boş dock'lar", "Empty docks")).tag(false)
                }
                .pickerStyle(.radioGroup)
            }
            Text(taken ? L("Bu adda bir profil var.", "A profile with this name exists.")
                       : L("Oluşturunca yeni profile geçilir. Dosyaların taşınmaz.", "You switch to the new profile right away. Your files don't move."))
                .font(.caption)
                .foregroundStyle(taken ? Color.orange : .secondary)
            HStack {
                Spacer()
                Button(L("Vazgeç", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Oluştur", "Create")) {
                    ProfileActions.create(trimmed(name), copyingCurrent: copy, currentName: trimmed(currentName))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmed(name).isEmpty || (first && trimmed(currentName).isEmpty) || taken)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

enum ProfileActions {
    static func create(_ name: String, copyingCurrent: Bool, currentName: String) {
        SettingsModel.shared.flush()
        ConfigStore.shared.update { $0.addProfile(named: name, copyingCurrent: copyingCurrent, currentName: currentName) }
    }

    static func switchTo(_ id: UUID) {
        SettingsModel.shared.flush()
        ConfigStore.shared.update { $0.switchProfile(to: id) }
    }

    static func next() {
        SettingsModel.shared.flush()
        ConfigStore.shared.update { $0.switchToNextProfile() }
    }

    /// An empty name keeps the old one.
    static func rename(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        ConfigStore.shared.update { s in
            if let i = s.profiles.firstIndex(where: { $0.id == id }) { s.profiles[i].name = n }
        }
    }

    static func delete(_ p: DockProfile) {
        let window = SettingsWindowController.shared.settingsWindow
        SettingsBackup.confirm(L("“\(p.name)” profili silinsin mi?", "Delete the “\(p.name)” profile?"),
                               L("Bu profilin dock'ları kaldırılır; klasörler ve dosyalar yerinde kalır. Önce otomatik yedek alınır.",
                                 "This profile's docks are removed; folders and files stay where they are. A backup is made first."),
                               button: L("Sil", "Delete"), window: window) { _ in
            SettingsBackup.report(SettingsBackup.commit { $0.removeProfile(p.id) }, window: window)
        }
    }
}
