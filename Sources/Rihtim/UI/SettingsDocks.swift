import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DocksSettingsView: View {
    @EnvironmentObject var m: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $m.selectedDockID) {
                    ForEach(m.settings.docks) { d in
                        DockListRow(dock: d).tag(d.id)
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack(spacing: 2) {
                    Button { m.selectedDockID = UIActions.newDock() } label: {
                        Image(systemName: "plus").frame(width: 22, height: 20)
                    }
                    .help(L("Yeni dock", "New dock"))
                    Button { removeSelected() } label: {
                        Image(systemName: "minus").frame(width: 22, height: 20)
                    }
                    .help(L("Dock'u sil", "Delete dock"))
                    .disabled(m.selectedDockID == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .frame(width: 200)
            .background(.background.opacity(0.4))

            Divider()

            if let id = m.selectedDockID, m.dock(id) != nil {
                DockDetailView(dockID: id)
                    .id(id)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "dock.rectangle").font(.system(size: 40)).foregroundStyle(.tertiary)
                    Text(L("Henüz dock yok", "No docks yet")).font(.title3)
                    Button(L("Dock ekle", "Add Dock")) { m.selectedDockID = UIActions.newDock() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 820, height: 660)
    }

    private func removeSelected() {
        guard let id = m.selectedDockID, let d = m.dock(id) else { return }
        let alert = NSAlert()
        alert.messageText = L("“\(d.name)” dock'u silinsin mi?", "Delete the “\(d.name)” dock?")
        alert.informativeText = L("Yalnızca dock kaldırılır; klasörler ve dosyalar yerinde kalır.",
                                  "Only the dock is removed; folders and files stay where they are.")
        alert.addButton(withTitle: L("Sil", "Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: L("Vazgeç", "Cancel"))
        let apply = { ConfigStore.shared.update { $0.docks.removeAll { $0.id == id } } }
        if d.items.isEmpty { apply(); return }
        if let w = SettingsWindowController.shared.settingsWindow {
            alert.beginSheetModal(for: w) { if $0 == .alertFirstButtonReturn { apply() } }
        } else if alert.runModal() == .alertFirstButtonReturn { apply() }
    }
}

struct DockListRow: View {
    let dock: DockDef
    var body: some View {
        HStack(spacing: 8) {
            EdgeGlyph(edge: dock.edge, selected: false)
                .frame(width: 24, height: 17)
            VStack(alignment: .leading, spacing: 1) {
                Text(dock.name.isEmpty ? "Dock" : dock.name).lineLimit(1)
                Text(dock.enabled ? L("\(dock.items.count) öğe", "\(dock.items.count) items") : L("Kapalı", "Off"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .opacity(dock.enabled ? 1 : 0.6)
        .padding(.vertical, 2)
    }
}

// MARK: detail

struct DockDetailView: View {
    @EnvironmentObject var m: SettingsModel
    let dockID: UUID

    private var dock: DockDef { m.dock(dockID) ?? DockDef(name: "") }

    var body: some View {
        Form {
            Section {
                TextField(L("Ad", "Name"), text: m.bindDock(dockID, \.name, fallback: ""))
                Toggle(L("Açık", "Enabled"), isOn: m.bindDock(dockID, \.enabled, fallback: true))
            }

            Section(L("Konum", "Placement")) {
                HStack {
                    Text(L("Kenar", "Edge"))
                    Spacer()
                    EdgePicker(selection: m.bindDock(dockID, \.edge, fallback: .left))
                }
                Picker(L("Ekran", "Display"), selection: m.bindDock(dockID, \.screenID, fallback: nil)) {
                    Text(L("Ana ekran", "Main display")).tag(String?.none)
                    ForEach(ScreenInfo.all) { s in
                        Text(s.name).tag(String?.some(s.id))
                    }
                    if let sid = dock.screenID, !ScreenInfo.all.contains(where: { $0.id == sid }) {
                        Text(L("Bağlı olmayan ekran", "Disconnected display")).tag(String?.some(sid))
                    }
                }
                LabeledContent(L("Kenar boyunca konum", "Position along edge")) {
                    HStack(spacing: 8) {
                        Text(dock.edge.isVertical ? L("Üst", "Top") : L("Sol", "Left"))
                            .font(.caption).foregroundStyle(.secondary)
                        Slider(value: m.bindDock(dockID, \.position, fallback: 0.5), in: 0...1)
                            .frame(width: 200)
                        Text(dock.edge.isVertical ? L("Alt", "Bottom") : L("Sağ", "Right"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent(L("Simge boyutu", "Icon size")) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill").font(.system(size: 9)).foregroundStyle(.secondary)
                        Slider(value: Binding(get: { dock.iconSize },
                                              set: { v in m.bindDock(dockID, \.iconSize, fallback: 52).wrappedValue = v.rounded() }),
                               in: 32...96)
                            .frame(width: 200)
                        Image(systemName: "folder.fill").font(.system(size: 15)).foregroundStyle(.secondary)
                        Text("\(Int(dock.iconSize)) pt").monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle(L("Otomatik gizle", "Automatically hide"), isOn: m.bindDock(dockID, \.autoHide, fallback: true))
                Toggle(L("Tam ekranda gizle", "Hide in full screen"), isOn: m.bindDock(dockID, \.hideInFullscreen, fallback: true))
            }

            Section {
                if dock.items.isEmpty {
                    Text(L("Bu dock boş. Aşağıdan klasör, dosya veya uygulama ekle — ya da Finder'dan dock'a sürükle.",
                           "This dock is empty. Add folders, files or apps below — or drag them onto the dock from Finder."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(dock.items) { item in
                    DockItemRow(dockID: dockID, item: item)
                        .onDrag { NSItemProvider(object: item.id.uuidString as NSString) }
                        .onDrop(of: [UTType.plainText], delegate: ItemReorderDelegate(dockID: dockID, target: item.id))
                }
            } header: {
                HStack {
                    Text(L("Öğeler", "Items"))
                    Spacer()
                    Text(L("Sıralamak için sürükle", "Drag to reorder")).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                HStack(spacing: 8) {
                    Button(L("Ekle…", "Add…")) {
                        UIActions.chooseAndAdd(to: dockID, attachedTo: SettingsWindowController.shared.settingsWindow)
                    }
                    Button {
                        m.libraryDockID = dockID
                        SettingsWindowController.shared.show(tab: .widgets)
                    } label: {
                        Label(L("Eklenti ekle…", "Add Widget…"), systemImage: "puzzlepiece.extension")
                    }
                    Spacer()
                    Button(L("Raf ekle", "Add Shelf")) { UIActions.addShelf(to: dockID) }
                        .disabled(dock.items.contains { $0.kind == .shelf })
                    Button(L("Ayırıcı ekle", "Add Separator")) { UIActions.addSeparator(to: dockID) }
                }
                .controlSize(.regular)
                .padding(.top, 4)
            }
        }
        .formStyle(.grouped)
    }
}

/// Drag-to-reorder that works inside a grouped Form (rows carry their UUID as text).
struct ItemReorderDelegate: DropDelegate {
    let dockID: UUID
    let target: UUID

    func performDrop(info: DropInfo) -> Bool {
        guard let p = info.itemProviders(for: [UTType.plainText]).first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, let src = UUID(uuidString: s), src != target else { return }
            DispatchQueue.main.async {
                ConfigStore.shared.updateDock(dockID) { d in
                    guard let from = d.items.firstIndex(where: { $0.id == src }),
                          let to = d.items.firstIndex(where: { $0.id == target }) else { return }
                    d.items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
                }
            }
        }
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
}

struct DockItemRow: View {
    @EnvironmentObject var m: SettingsModel
    let dockID: UUID
    let item: DockItem
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool
    @State private var optionsOpen = false
    @State private var groupOpen = false

    private var libraryEntry: LibraryEntry? {
        switch item.kind {
        case .widget: return item.widget.map { .widget($0.type) }
        case .group: return .group
        case .runningApps: return .runningApps
        default: return nil
        }
    }

    /// Widgets with something to set (link address, city, timer length, clock format).
    private var hasOptions: Bool {
        guard let t = item.widget?.type else { return false }
        return [.link, .weather, .timer, .clock].contains(t)
    }

    private var defaultName: String {
        var copy = item
        copy.customName = nil
        return copy.kind == .separator ? L("Ayırıcı", "Separator") : copy.displayName
    }

    private var subtitle: String {
        switch item.kind {
        case .shelf: return L("Raf — dosyaları geçici olarak burada tut", "Shelf — park files here for later")
        case .separator: return L("Simgeleri gruplara ayırır", "Splits icons into groups")
        case .widget: return item.widget.map(WidgetOptionText.summary) ?? ""
        case .group:
            let names = (item.children ?? []).map(\.displayName)
            return names.isEmpty ? L("Boş grup — uygulama ekle", "Empty group — add apps") : names.joined(separator: ", ")
        case .runningApps: return L("Şu an açık olan uygulamalar", "The apps you have open right now")
        default: return (item.url?.path ?? item.path).replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            icon
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                if item.kind == .separator {
                    Text(defaultName).foregroundStyle(.secondary)
                } else if editing {
                    TextField(L("Etiket", "Label"), text: $draft, prompt: Text(defaultName))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .focused($focused)
                        .onSubmit { commitRename() }
                        .onExitCommand { editing = false }
                        .onChange(of: focused) { _, f in if !f { commitRename() } }
                } else {
                    Text(item.displayName)
                        .lineLimit(1)
                        .onTapGesture(count: 2) { beginRename() }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if hasOptions && !editing {
                Button { optionsOpen = true } label: {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L("Eklenti ayarları", "Widget options"))
                .popover(isPresented: $optionsOpen, arrowEdge: .trailing) {
                    WidgetOptionsEditor(dockID: dockID, itemID: item.id)
                }
            }
            if item.kind == .group && !editing {
                Button { groupOpen = true } label: {
                    Image(systemName: "square.grid.2x2").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L("Grubu düzenle", "Edit group"))
            }
            if item.kind != .separator && !editing {
                Button { beginRename() } label: {
                    Image(systemName: "pencil").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L("Etiketi değiştir", "Rename label"))
            }
            if !item.exists {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help(L("Bulunamadı — taşınmış ya da silinmiş olabilir.", "Not found — it may have been moved or deleted."))
            }
            Button {
                DesktopTidy.remove(item, fromDock: dockID)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(DesktopTidy.isStored(item.url)
                  ? L("Dock'tan kaldır ve masaüstüne geri koy", "Remove from dock and put back on the Desktop")
                  : L("Dock'tan kaldır (dosyaya dokunulmaz)", "Remove from dock (the file is untouched)"))
        }
        .padding(.vertical, 1)
        .sheet(isPresented: $groupOpen) {
            GroupEditorSheet(title: L("Grubu düzenle", "Edit Group"), saveTitle: L("Kaydet", "Save"),
                             name: item.customName ?? "",
                             apps: (item.children ?? []).compactMap(\.url)) { name, apps in
                let n = name.trimmingCharacters(in: .whitespaces)
                let title = n.isEmpty ? L("Grup", "Group") : n
                let children = apps.map { DockItem(kind: .app, url: $0) }
                ConfigStore.shared.updateDock(dockID) { d in
                    guard let i = d.items.firstIndex(where: { $0.id == item.id }) else { return }
                    d.items[i].customName = title
                    d.items[i].children = children
                }
            }
        }
        .onAppear {
            // Visual checks: RIHTIM_UI_OPEN=widget-options / group-editor opens the first matching editor.
            guard UIActions.isDryRun, let want = ProcessInfo.processInfo.environment["RIHTIM_UI_OPEN"] else { return }
            let first = m.dock(dockID)?.items.first { want == "group-editor" ? $0.kind == .group : $0.widget?.type == .link }
            guard first?.id == item.id else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if want == "group-editor" { groupOpen = true } else { optionsOpen = true }
            }
        }
        .contextMenu {
            if hasOptions {
                Button(L("Eklenti ayarları…", "Widget Options…")) { optionsOpen = true }
            }
            if item.kind == .group {
                Button(L("Grubu düzenle…", "Edit Group…")) { groupOpen = true }
            }
            if item.kind != .separator {
                Button(L("Yeniden adlandır", "Rename")) { beginRename() }
                Divider()
            }
            Button(L("Yukarı taşı", "Move Up")) { move(-1) }
            Button(L("Aşağı taşı", "Move Down")) { move(1) }
            if let u = item.url {
                Divider()
                Button(L("Finder'da göster", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            }
            Divider()
            Button(L("Kaldır", "Remove")) {
                DesktopTidy.remove(item, fromDock: dockID)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        switch item.kind {
        case .separator:
            RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.5)).frame(width: 2, height: 24)
        case .shelf:
            Image(systemName: "tray.full.fill")
                .font(.system(size: 20))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.gradient))
        case .widget, .group, .runningApps:
            if let e = libraryEntry { LibraryTile(entry: e, size: 28) }
        default:
            Image(nsImage: item.icon).resizable().interpolation(.high)
        }
    }

    private func beginRename() {
        draft = item.customName ?? ""
        editing = true
        DispatchQueue.main.async { focused = true }
    }

    /// Empty label = back to the real file name.
    private func commitRename() {
        guard editing else { return }
        editing = false
        let v = draft.trimmingCharacters(in: .whitespaces)
        ConfigStore.shared.updateDock(dockID) { d in
            if let i = d.items.firstIndex(where: { $0.id == item.id }) { d.items[i].customName = v.isEmpty ? nil : v }
        }
    }

    private func move(_ delta: Int) {
        ConfigStore.shared.updateDock(dockID) { d in
            guard let i = d.items.firstIndex(where: { $0.id == item.id }) else { return }
            let j = i + delta
            guard j >= 0, j < d.items.count else { return }
            d.items.swapAt(i, j)
        }
    }
}

// MARK: edge picker

struct EdgePicker: View {
    @Binding var selection: DockEdge

    var body: some View {
        HStack(spacing: 10) {
            ForEach([DockEdge.left, .right, .top, .bottom], id: \.self) { e in
                Button { selection = e } label: {
                    VStack(spacing: 3) {
                        EdgeGlyph(edge: e, selected: selection == e)
                            .frame(width: 40, height: 28)
                        Text(Self.name(e))
                            .font(.caption)
                            .foregroundStyle(selection == e ? Color.accentColor : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.name(e))
                .accessibilityAddTraits(selection == e ? .isSelected : [])
            }
        }
    }

    static func name(_ e: DockEdge) -> String {
        switch e {
        case .left: return L("Sol", "Left")
        case .right: return L("Sağ", "Right")
        case .top: return L("Üst", "Top")
        case .bottom: return L("Alt", "Bottom")
        }
    }
}

/// A tiny screen with the dock bar on one edge.
struct EdgeGlyph: View {
    let edge: DockEdge
    let selected: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let tint = selected ? Color.accentColor : Color.secondary
            ZStack {
                RoundedRectangle(cornerRadius: max(2, h * 0.14), style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                RoundedRectangle(cornerRadius: max(2, h * 0.14), style: .continuous)
                    .strokeBorder(tint.opacity(selected ? 1 : 0.6), lineWidth: selected ? 1.5 : 1)
                let thick = max(2.5, min(w, h) * 0.16)
                let inset = max(2.5, min(w, h) * 0.12)
                Capsule()
                    .fill(tint)
                    .frame(width: edge.isVertical ? thick : w * 0.5, height: edge.isVertical ? h * 0.56 : thick)
                    .position(x: edge == .left ? inset + thick / 2 : edge == .right ? w - inset - thick / 2 : w / 2,
                              y: edge == .top ? inset + thick / 2 : edge == .bottom ? h - inset - thick / 2 : h / 2)
            }
        }
    }
}

struct ScreenInfo: Identifiable {
    let id: String
    let name: String

    static var all: [ScreenInfo] {
        NSScreen.screens.compactMap { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let main = s == NSScreen.screens.first
            return ScreenInfo(id: String(n.uint32Value), name: s.localizedName + (main ? L(" (ana)", " (main)") : ""))
        }
    }
}
