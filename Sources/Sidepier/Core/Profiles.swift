import Foundation

/// Dock profiles. `settings.docks` is the live set; profiles hold stored copies.
/// Pure functions on `AppSettings`, so they can be tested without the app running.
extension AppSettings {
    /// Creates a profile and makes it active. The first call also stores the current docks as `currentName`.
    mutating func addProfile(named name: String, copyingCurrent: Bool, currentName: String) {
        if profiles.isEmpty {
            let current = DockProfile(name: currentName, docks: docks)
            profiles = [current]
            activeProfileID = current.id
        }
        storeActiveProfile()
        var next = docks.map { d -> DockDef in
            var d = d
            d.id = UUID()
            d.items = copyingCurrent ? d.items.map { var i = $0; i.id = UUID(); return i } : []
            return d
        }
        if next.isEmpty { next = [DockDef(name: name)] }
        let p = DockProfile(name: name, docks: next)
        profiles.append(p)
        activeProfileID = p.id
        docks = p.docks
    }

    mutating func switchProfile(to id: UUID) {
        guard id != activeProfileID, let p = profiles.first(where: { $0.id == id }) else { return }
        storeActiveProfile()
        activeProfileID = id
        docks = p.docks
    }

    mutating func switchToNextProfile() {
        guard profiles.count > 1 else { return }
        let i = profiles.firstIndex { $0.id == activeProfileID } ?? -1
        switchProfile(to: profiles[(i + 1) % profiles.count].id)
    }

    /// Removes a stored profile. The active one can't be removed (switch first).
    mutating func removeProfile(_ id: UUID) {
        guard id != activeProfileID else { return }
        profiles.removeAll { $0.id == id }
    }

    private mutating func storeActiveProfile() {
        if let i = profiles.firstIndex(where: { $0.id == activeProfileID }) { profiles[i].docks = docks }
    }
}
