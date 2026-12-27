import Foundation

/// Where an item sits in the live docks: directly in a dock, or inside one of its groups.
struct DockItemPlace {
    var item: DockItem
    var dockID: UUID
    var groupID: UUID?
    var index: Int
}

/// Pure functions on `AppSettings` (tested by DockSelfTest).
extension AppSettings {
    func place(of id: UUID) -> DockItemPlace? {
        for d in docks {
            if let i = d.items.firstIndex(where: { $0.id == id }) {
                return DockItemPlace(item: d.items[i], dockID: d.id, groupID: nil, index: i)
            }
            for g in d.items {
                if let kids = g.children, let i = kids.firstIndex(where: { $0.id == id }) {
                    return DockItemPlace(item: kids[i], dockID: d.id, groupID: g.id, index: i)
                }
            }
        }
        return nil
    }

    /// The list `place` belongs to; nil when its dock or group is gone.
    func siblings(of place: DockItemPlace) -> [DockItem]? {
        guard let d = docks.first(where: { $0.id == place.dockID }) else { return nil }
        guard let g = place.groupID else { return d.items }
        return d.items.first { $0.id == g && $0.kind == .group }.map { $0.children ?? [] }
    }

    mutating func setSiblings(of place: DockItemPlace, _ list: [DockItem]) {
        guard let d = docks.firstIndex(where: { $0.id == place.dockID }) else { return }
        guard let g = place.groupID else { docks[d].items = list; return }
        if let i = docks[d].items.firstIndex(where: { $0.id == g }) { docks[d].items[i].children = list }
    }

    /// Takes the item out of its dock or group and returns where it was.
    @discardableResult
    mutating func removeItem(_ id: UUID) -> DockItemPlace? {
        guard let p = place(of: id), var list = siblings(of: p) else { return nil }
        list.remove(at: p.index)
        setSiblings(of: p, list)
        return p
    }

    /// Moves an item (from any dock or group) to `index` of a dock's items (index counted without the item).
    mutating func moveItem(_ id: UUID, toDock dockID: UUID, index: Int) -> Bool {
        guard let from = place(of: id), let target = docks.first(where: { $0.id == dockID }) else { return false }
        if from.dockID != dockID, from.item.kind == .shelf, target.items.contains(where: { $0.kind == .shelf }) { return false }
        removeItem(id)
        guard let to = docks.firstIndex(where: { $0.id == dockID }) else { return false }
        docks[to].items.insert(from.item, at: min(max(0, index), docks[to].items.count))
        return true
    }
}
