import AppKit
import SwiftUI

struct DesktopSettingsView: View {
    @EnvironmentObject var m: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { m.settings.hideDesktopIcons },
                                     set: { v in
                                         DesktopIcons.confirmAndApply(hidden: v, window: SettingsWindowController.shared.settingsWindow) { _ in }
                                     })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Masaüstü simgelerini gizle", "Hide desktop icons"))
                        Text(L("Masaüstün tertemiz görünür; klasörlerine dock'tan ulaşırsın.",
                               "Keeps your desktop clean; reach your folders from the dock."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }

            Section(L("Ne olur?", "What happens?")) {
                InfoRow(symbol: "doc.on.doc", text: L("Dosyaların masaüstünde kalır, hiçbir şey taşınmaz ya da silinmez; yalnızca simgeleri görünmez olur.",
                                                     "Your files stay on the Desktop — nothing is moved or deleted; only their icons are hidden."))
                InfoRow(symbol: "arrow.clockwise", text: L("Finder kısa bir süre yeniden başlar; açık Finder pencereleri yeniden açılır.",
                                                          "Finder restarts briefly; open Finder windows reopen."))
                InfoRow(symbol: "arrow.uturn.backward", text: L("Bu ayarı kapattığında simgeler geri gelir.",
                                                               "Turn this off to bring the icons back."))
                if UIActions.isDryRun {
                    InfoRow(symbol: "testtube.2", text: L("Test modu: komutlar çalıştırılmaz, dry-run.log dosyasına yazılır.",
                                                         "Test mode: commands are not run, they are written to dry-run.log."))
                }
            }

            Section(L("Masaüstü klasörleri", "Desktop folders")) {
                LabeledContent(L("Yeni klasörleri sol dock'a ekle", "Add new folders to the left dock")) {
                    Button(L("Masaüstündeki klasörleri ekle", "Add Desktop Folders")) {
                        let id = m.settings.docks.first(where: { $0.edge == .left })?.id ?? m.settings.docks.first?.id
                        UIActions.importDesktopFolders(into: id)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 600, height: 440)
    }
}

struct InfoRow: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AboutSettingsView: View {
    @EnvironmentObject var m: SettingsModel

    private var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = info?["CFBundleVersion"] as? String
        return b.map { "\(v) (\($0))" } ?? v
    }

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: AppIcon.image(size: 128))
                .resizable()
                .frame(width: 128, height: 128)
            Text("Rıhtım \(shortVersion)")
                .font(.system(size: 22, weight: .semibold))
            Text(L("Sürüm \(version)", "Version \(version)"))
                .font(.callout).foregroundStyle(.secondary)
            Text(L("Ücretsiz ve açık kaynak (MIT)", "Free and open source (MIT)"))
                .font(.callout)
                .padding(.top, 4)
            Text(L("Masaüstündeki klasörlerin için ekranın kenarında ikinci bir dock. Swift, AppKit ve SwiftUI ile yapıldı; simgeler macOS'un kendi simgeleri.",
                   "A second dock on the edge of your screen for your Desktop folders. Built with Swift, AppKit and SwiftUI; icons are macOS's own."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button(L("Ayar dosyasını Finder'da göster", "Show Settings File in Finder")) {
                ConfigStore.shared.saveNow()
                NSWorkspace.shared.activateFileViewerSelecting([ConfigStore.shared.fileURL])
            }
            .padding(.top, 8)
        }
        .padding(30)
        .frame(width: 600, height: 400)
    }
}
