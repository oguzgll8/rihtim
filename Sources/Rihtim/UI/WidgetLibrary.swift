import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One card in the widget library: a live widget, an app group or the "open apps" section.
enum LibraryEntry: Hashable, Identifiable {
    case widget(WidgetType)
    case group
    case runningApps

    var id: String {
        switch self {
        case .widget(let t): return t.rawValue
        case .group: return "group"
        case .runningApps: return "runningApps"
        }
    }

    static var widgets: [LibraryEntry] { WidgetRegistry.catalog.map { .widget($0) } }
    static let apps: [LibraryEntry] = [.group, .runningApps]

    var title: String {
        switch self {
        case .widget(let t): return t.title
        case .group: return L("Uygulama grubu", "App Group")
        case .runningApps: return L("Açık uygulamalar", "Open Apps")
        }
    }

    var symbol: String {
        switch self {
        case .widget(let t): return t.symbol
        case .group: return "square.grid.2x2.fill"
        case .runningApps: return "macwindow.on.rectangle"
        }
    }

    var blurb: String {
        switch self {
        case .widget(let t): return t.blurb
        case .group: return L("Birkaç uygulamayı tek simgede topla, dock sade kalsın.",
                              "Several apps under one icon, so the dock stays tidy.")
        case .runningApps: return L("Şu an açık olan uygulamalar dock'ta kendiliğinden görünür.",
                                    "The apps you have open show up in the dock by themselves.")
        }
    }

    /// Asks for something before it can be added (a web address or a city).
    var needsInput: Bool { self == .widget(.link) || self == .widget(.weather) }

    /// Top and bottom colour of the icon tile (System Settings style).
    var colors: (NSColor, NSColor) {
        func c(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        switch self {
        case .widget(.music): return (c(1.00, 0.38, 0.48), c(0.96, 0.16, 0.33))
        case .widget(.clock): return (c(0.42, 0.44, 0.50), c(0.18, 0.19, 0.23))
        case .widget(.date): return (c(1.00, 0.45, 0.40), c(0.92, 0.22, 0.22))
        case .widget(.calendar): return (c(1.00, 0.58, 0.32), c(0.94, 0.33, 0.18))
        case .widget(.weather): return (c(0.38, 0.74, 1.00), c(0.13, 0.46, 0.95))
        case .widget(.battery): return (c(0.42, 0.86, 0.47), c(0.16, 0.64, 0.30))
        case .widget(.cpu): return (c(0.52, 0.56, 1.00), c(0.32, 0.30, 0.90))
        case .widget(.memory): return (c(0.32, 0.83, 0.86), c(0.08, 0.57, 0.69))
        case .widget(.timer): return (c(1.00, 0.74, 0.26), c(0.98, 0.50, 0.10))
        case .widget(.link): return (c(0.78, 0.52, 1.00), c(0.55, 0.30, 0.90))
        case .group: return (c(0.62, 0.64, 0.70), c(0.40, 0.42, 0.50))
        case .runningApps: return (c(0.42, 0.53, 0.80), c(0.24, 0.31, 0.56))
        }
    }

    /// Small tile for menus.
    func menuImage(size: CGFloat = 18) -> NSImage {
        let (top, bottom) = colors
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: size * 0.24, yRadius: size * 0.24)
            NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -90)
            let cfg = NSImage.SymbolConfiguration(pointSize: size * 0.52, weight: .semibold)
                .applying(.init(paletteColors: [.white]))
            if let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let s = sym.size
                sym.draw(in: NSRect(x: (size - s.width) / 2, y: (size - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
        return img
    }
}

/// Gradient icon tile with a white SF Symbol, like System Settings.
struct LibraryTile: View {
    let entry: LibraryEntry
    var size: CGFloat = 40

    var body: some View {
        let (top, bottom) = entry.colors
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(LinearGradient(colors: [Color(nsColor: top), Color(nsColor: bottom)], startPoint: .top, endPoint: .bottom))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
            )
            .overlay(
                Image(systemName: entry.symbol)
                    .font(.system(size: size * 0.48, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 0.5, y: 0.5)
            )
            .frame(width: size, height: size)
            .shadow(color: Color(nsColor: bottom).opacity(0.25), radius: 2, y: 1)
    }
}

/// Adding library entries to a dock. Values are computed before `ConfigStore.update` (L() reads settings).
enum WidgetActions {
    /// The dock new things go to from the menu bar: the first enabled dock (else the first, else a new one).
    static func defaultDockID() -> UUID {
        let docks = ConfigStore.shared.settings.docks
        if let d = docks.first(where: { $0.enabled }) ?? docks.first { return d.id }
        return UIActions.newDock()
    }

    /// Inserts before a trailing shelf / separator, so the shelf stays at the end like FirstRun builds it.
    static func insert(_ item: DockItem, into dockID: UUID) {
        ConfigStore.shared.updateDock(dockID) { d in
            var at = d.items.count
            while at > 0, [.shelf, .separator].contains(d.items[at - 1].kind) { at -= 1 }
            d.items.insert(item, at: at)
        }
    }

    static func addWidget(_ type: WidgetType, options: [String: String] = [:], to dockID: UUID) {
        insert(DockItem(widget: WidgetSpec(type: type, options: options)), into: dockID)
    }

    static func addRunningApps(to dockID: UUID) {
        insert(DockItem(kind: .runningApps), into: dockID)
    }

    static func addGroup(name: String, apps: [URL], to dockID: UUID) {
        let n = name.trimmingCharacters(in: .whitespaces)
        let title = n.isEmpty ? L("Grup", "Group") : n
        insert(DockItem(groupNamed: title, children: apps.map { DockItem(kind: .app, url: $0) }), into: dockID)
    }

    static func hasRunningApps(_ dockID: UUID) -> Bool {
        ConfigStore.shared.settings.docks.first { $0.id == dockID }?.items.contains { $0.kind == .runningApps } ?? false
    }

    /// "apple.com" → "https://apple.com". nil when it can't be a web address.
    static func normalizedLink(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = u.host, !host.isEmpty, host.contains(".") || host == "localhost",
              !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return u.absoluteString
    }

    /// Open panel limited to apps, starting in /Applications.
    static func chooseApps(window: NSWindow?, done: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.application]
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = L("Ekle", "Add")
        panel.message = L("Gruba eklenecek uygulamaları seç.", "Choose the apps for the group.")
        let finish: (NSApplication.ModalResponse) -> Void = { r in done(r == .OK ? panel.urls : []) }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    /// Menu bar flow for link / weather: a small native prompt. Returns the options, or nil if cancelled.
    static func promptOptions(for type: WidgetType) -> [String: String]? {
        let alert = NSAlert()
        alert.icon = LibraryEntry.widget(type).menuImage(size: 64)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        if type == .link {
            alert.messageText = L("Web bağlantısı ekle", "Add a Web Link")
            alert.informativeText = L("Açmak istediğin sitenin adresini yaz.", "Type the address of the site.")
            field.placeholderString = "apple.com"
        } else {
            alert.messageText = L("Hava durumu ekle", "Add Weather")
            alert.informativeText = L("Hangi şehrin havasını görmek istersin? Konum izni gerekmez.",
                                      "Which city's weather would you like? No location access needed.")
            field.placeholderString = L("İstanbul", "London")
        }
        alert.accessoryView = field
        alert.addButton(withTitle: L("Ekle", "Add"))
        alert.addButton(withTitle: L("Vazgeç", "Cancel"))
        alert.window.initialFirstResponder = field
        UIActions.activate()
        while alert.runModal() == .alertFirstButtonReturn {
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if type == .weather {
                if !text.isEmpty { return ["city": text] }
            } else if let url = normalizedLink(text) {
                return ["url": url]
            }
            alert.informativeText = type == .link
                ? L("Bu bir web adresine benzemiyor. Örnek: apple.com", "That doesn't look like a web address. Example: apple.com")
                : L("Bir şehir adı yaz.", "Type a city name.")
            NSSound.beep()
        }
        return nil
    }
}

// MARK: - Library tab

struct WidgetLibraryView: View {
    @EnvironmentObject var m: SettingsModel
    @State private var groupEditor = false

    private var targetID: UUID? {
        if let id = m.libraryDockID, m.dock(id) != nil { return id }
        return m.settings.docks.first(where: { $0.enabled })?.id ?? m.settings.docks.first?.id
    }

    private let columns = [GridItem(.adaptive(minimum: 260), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                targetBar
                section(L("Canlı eklentiler", "Live widgets"), LibraryEntry.widgets)
                section(L("Uygulamalar", "Apps"), LibraryEntry.apps)
                Text(L("Eklediklerin Dock'lar bölümünde listelenir; ayarlarını oradan değiştirir, sürükleyerek sıralarsın.",
                       "What you add appears in the Docks section, where you can change its options and drag to reorder."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            .padding(20)
        }
        .sheet(isPresented: $groupEditor) {
            GroupEditorSheet(title: L("Yeni uygulama grubu", "New App Group"), saveTitle: L("Grubu ekle", "Add Group"),
                             name: "", apps: []) { name, apps in
                if let id = targetID { WidgetActions.addGroup(name: name, apps: apps, to: id) }
            }
        }
        .onAppear { openPendingGroupEditor() }
        .onChange(of: m.wantsGroupEditor) { _, _ in openPendingGroupEditor() }
    }

    private func openPendingGroupEditor() {
        if m.wantsGroupEditor { m.wantsGroupEditor = false; groupEditor = true }
    }

    @ViewBuilder private var targetBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Dock'una canlı eklentiler ekle", "Add live widgets to your dock"))
                    .font(.headline)
                Text(L("Müzik, saat, hava durumu ve daha fazlası. İzin istemeyenler hemen çalışır.",
                       "Music, clock, weather and more. Most need no permission at all."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if m.settings.docks.count > 1 {
                Picker(L("Dock", "Dock"), selection: Binding(get: { targetID ?? UUID() }, set: { m.libraryDockID = $0 })) {
                    ForEach(m.settings.docks) { d in
                        Text((d.name.isEmpty ? "Dock" : d.name) + (d.enabled ? "" : L(" (kapalı)", " (off)"))).tag(d.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 170)
                .help(L("Eklenecek dock", "Dock to add to"))
            }
        }
        .padding(14)
        .background(CardBackground())
    }

    @ViewBuilder private func section(_ title: String, _ entries: [LibraryEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(entries) { e in
                    LibraryCard(entry: e, dockID: targetID, openGroupEditor: { groupEditor = true })
                }
            }
        }
    }
}

struct CardBackground: View {
    var highlighted = false
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(highlighted ? 1 : 0.85))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(highlighted ? 0.14 : 0.08), lineWidth: 1))
            .shadow(color: .black.opacity(highlighted ? 0.08 : 0.03), radius: highlighted ? 6 : 2, y: 1)
    }
}

struct LibraryCard: View {
    @EnvironmentObject var m: SettingsModel
    let entry: LibraryEntry
    let dockID: UUID?
    let openGroupEditor: () -> Void
    @State private var hovering = false
    @State private var justAdded = false
    @State private var asking = false

    private var alreadyThere: Bool {
        guard entry == .runningApps, let dockID else { return false }
        return m.dock(dockID)?.items.contains { $0.kind == .runningApps } ?? false
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LibraryTile(entry: entry, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).font(.system(size: 13, weight: .semibold))
                Text(entry.blurb)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            addButton
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
        .background(CardBackground(highlighted: hovering))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    @ViewBuilder private var addButton: some View {
        let done = justAdded || alreadyThere
        Button {
            add()
        } label: {
            if done {
                Label(L("Eklendi", "Added"), systemImage: "checkmark")
            } else {
                Text(entry == .group || entry.needsInput ? L("Ekle…", "Add…") : L("Ekle", "Add"))
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(dockID == nil || alreadyThere)
        .accessibilityLabel(done ? L("\(entry.title) eklendi", "\(entry.title) added") : L("\(entry.title) ekle", "Add \(entry.title)"))
        .help(alreadyThere ? L("Bu dock'ta zaten var.", "Already in this dock.") : L("Seçili dock'a ekle", "Add to the selected dock"))
        .popover(isPresented: $asking, arrowEdge: .bottom) {
            if case .widget(let t) = entry, let dockID {
                QuickOptionsPrompt(type: t) { options in
                    WidgetActions.addWidget(t, options: options, to: dockID)
                    asking = false
                    flashAdded()
                } cancel: { asking = false }
            }
        }
    }

    private func add() {
        guard let dockID else { return }
        switch entry {
        case .group: openGroupEditor()
        case .runningApps: WidgetActions.addRunningApps(to: dockID); flashAdded()
        case .widget(let t):
            if entry.needsInput { asking = true } else { WidgetActions.addWidget(t, to: dockID); flashAdded() }
        }
    }

    private func flashAdded() {
        withAnimation { justAdded = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { justAdded = false } }
    }
}

/// Popover asking for the web address / city before adding a link or weather widget.
struct QuickOptionsPrompt: View {
    let type: WidgetType
    let add: ([String: String]) -> Void
    let cancel: () -> Void
    @State private var text = ""
    @State private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(type == .link ? L("Web adresi", "Web address") : L("Şehir", "City"))
                .font(.headline)
            TextField("", text: $text, prompt: Text(type == .link ? "apple.com" : L("İstanbul", "London")))
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onSubmit(submit)
                .onChange(of: text) { _, _ in invalid = false }
            if invalid {
                Text(type == .link ? L("Bu bir web adresine benzemiyor.", "That doesn't look like a web address.")
                                   : L("Bir şehir adı yaz.", "Type a city name."))
                    .font(.caption).foregroundStyle(.red)
            } else if type == .weather {
                Text(L("Konum izni gerekmez.", "No location access needed."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(L("Vazgeç", "Cancel"), action: cancel)
                Button(L("Ekle", "Add"), action: submit)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
    }

    private func submit() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if type == .link {
            guard let url = WidgetActions.normalizedLink(t) else { invalid = true; NSSound.beep(); return }
            add(["url": url])
        } else {
            guard !t.isEmpty else { invalid = true; NSSound.beep(); return }
            add(["city": t])
        }
    }
}

// MARK: - Group editor

/// Name + apps. Used for a new group (library) and to edit an existing one (Docks tab).
struct GroupEditorSheet: View {
    let title: String
    let saveTitle: String
    @State var name: String
    @State var apps: [URL]
    let save: (String, [URL]) -> Void
    @Environment(\.dismiss) private var dismiss

    init(title: String, saveTitle: String, name: String, apps: [URL], save: @escaping (String, [URL]) -> Void) {
        self.title = title
        self.saveTitle = saveTitle
        _name = State(initialValue: name)
        _apps = State(initialValue: apps)
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                LibraryTile(entry: .group, size: 36)
                Text(title).font(.system(size: 15, weight: .semibold))
            }
            LabeledContent(L("Ad", "Name")) {
                TextField("", text: $name, prompt: Text(L("Örneğin: Tasarım", "e.g. Design")))
                    .textFieldStyle(.roundedBorder)
            }
            VStack(spacing: 0) {
                if apps.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "square.dashed").font(.system(size: 26)).foregroundStyle(.tertiary)
                        Text(L("Henüz uygulama yok", "No apps yet")).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(apps.enumerated()), id: \.element) { i, url in
                                HStack(spacing: 10) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                        .resizable().interpolation(.high).frame(width: 24, height: 24)
                                    Text(FileManager.default.displayName(atPath: url.path)).lineLimit(1)
                                    Spacer()
                                    Button { apps.remove(at: i) } label: {
                                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .help(L("Gruptan çıkar", "Remove from group"))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                if i < apps.count - 1 { Divider().padding(.leading, 44) }
                            }
                        }
                    }
                    .frame(minHeight: 120, maxHeight: 220)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            HStack {
                Button {
                    WidgetActions.chooseApps(window: nil) { urls in
                        let known = Set(apps.map(\.path))
                        apps += urls.filter { !known.contains($0.path) }
                    }
                } label: {
                    Label(L("Uygulama ekle…", "Add Apps…"), systemImage: "plus")
                }
                Spacer()
                Button(L("Vazgeç", "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle) {
                    save(name, apps)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(apps.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
