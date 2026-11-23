import Foundation

/// First launch: one empty dock on the left (just the shelf). The user drags in what they want;
/// nothing is added from the Desktop automatically.
enum FirstRun {
    static func setUp() {
        let items = [DockItem(kind: .shelf)]
        let dock = DockDef(name: L("Masaüstü", "Desktop"), edge: .left, items: items)
        ConfigStore.shared.update { s in
            s.docks = [dock]
            s.firstRunDone = true
        }
        ConfigStore.shared.saveNow()
    }
}
