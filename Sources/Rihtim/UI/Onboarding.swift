import AppKit
import SwiftUI

/// OWNER: UI agent (D). Small welcome window shown once after the first run.
enum Onboarding {
    private static var window: NSWindow?

    static func show() {
        if let window { window.makeKeyAndOrderFront(nil); UIActions.activate(); return }
        let host = NSHostingController(rootView: OnboardingView(close: { close() }))
        host.sizingOptions = [.preferredContentSize]
        let w = NSWindow(contentViewController: host)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.title = L("Rıhtım'a hoş geldin", "Welcome to Rıhtım")
        w.center()
        window = w
        if ProcessInfo.processInfo.environment["RIHTIM_QUIET"] == "1" {
            w.orderFrontRegardless()
        } else {
            w.makeKeyAndOrderFront(nil)
            UIActions.activate()
        }
    }

    static func close() {
        window?.close()
        window = nil
    }
}

struct OnboardingView: View {
    let close: () -> Void

    private var folderCount: Int {
        ConfigStore.shared.settings.docks.first?.items.filter { $0.kind == .folder }.count ?? 0
    }

    var body: some View {
        let s = ConfigStore.shared.settings
        VStack(spacing: 14) {
            Image(nsImage: AppIcon.image(size: 96))
                .resizable()
                .frame(width: 96, height: 96)
                .padding(.top, 6)
            Text(L("Rıhtım'a hoş geldin", "Welcome to Rıhtım"))
                .font(.system(size: 20, weight: .semibold))
            Text(folderCount > 0
                 ? L("Masaüstündeki klasörlerin sol kenardaki dock'a eklendi. Fareyi ekranın sol kenarına götür.",
                     "Your Desktop folders were added to the dock on the left edge. Move the pointer to the left edge of the screen.")
                 : L("Sol kenarda boş bir dock hazır. Masaüstündeki klasör ve dosyaları ekranın sol kenarına sürükle: dock açılır, bıraktığın şey masaüstünden kalkıp Rıhtım klasörüne taşınır. Sağ tık → Masaüstüne geri koy ile geri alırsın.",
                     "An empty dock is ready on the left edge. Drag folders and files from your Desktop to the left edge: the dock opens, and what you drop leaves the Desktop for the Rıhtım folder. Right-click → Put Back on Desktop undoes it."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                if s.toggleHotKey != nil {
                    ShortcutHint(keys: HotKeyFormat.string(s.toggleHotKey), text: L("Dock'ları göster/gizle", "Show/hide docks"))
                }
                if s.searchHotKey != nil {
                    ShortcutHint(keys: HotKeyFormat.string(s.searchHotKey), text: L("Dosya ara", "Search files"))
                }
                HStack(spacing: 10) {
                    Image(systemName: "hand.draw")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 58)
                    Text(L("Kaldırmak için simgeyi dock'tan uzağa sürükle; “Geri al” ile döner.",
                           "Drag an icon away from the dock to remove it; “Undo” brings it back."))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 58)
                    Text(L("Müzik, saat, hava durumu gibi eklentiler: Ayarlar › Eklentiler.",
                           "Widgets like music, clock and weather: Settings › Widgets."))
                }
                HStack(spacing: 10) {
                    Image(nsImage: StatusMenu.templateIcon())
                        .renderingMode(.template)
                        .foregroundStyle(.secondary)
                        .frame(width: 58)
                    Text(L("Diğer her şey menü çubuğundaki simgede.", "Everything else is in the menu bar icon."))
                }
            }
            .font(.callout)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))

            HStack {
                Button(L("Ayarlar", "Settings")) {
                    close()
                    SettingsWindowController.shared.show()
                }
                Spacer()
                Button(L("Tamam", "OK")) { close() }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 2)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 22)
        .padding(.top, 18)
        .frame(width: 420)
    }
}

struct ShortcutHint: View {
    let keys: String
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            Text(keys)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
                .fixedSize()
                .frame(minWidth: 58)
            Text(text)
        }
    }
}
