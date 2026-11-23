import Foundation

/// First launch: one dock on the left holding the Desktop's folders + the shelf.
enum FirstRun {
    static func setUp() {
        var items = DesktopImport.desktopFolderItems()
        items.append(DockItem(kind: .separator))
        items.append(DockItem(kind: .shelf))
        let dock = DockDef(name: L("Masaüstü", "Desktop"), edge: .left, items: items)
        ConfigStore.shared.update { s in
            s.docks = [dock]
            s.firstRunDone = true
        }
        ConfigStore.shared.saveNow()
    }
}
