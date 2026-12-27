import AppKit
import Carbon.HIToolbox

/// Global hot keys through Carbon `RegisterEventHotKey` (needs no Accessibility permission).
final class DockHotKeys {
    static let shared = DockHotKeys()
    static let signature: OSType = 0x5248_544D // 'RHTM'

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?
    private var current: [HotKeyDef?] = []
    /// True while the settings window records a new shortcut (so the same combo can be re-recorded).
    private var suspended = false
    private var recordingObserver: NSObjectProtocol?

    private init() {
        recordingObserver = NotificationCenter.default.addObserver(forName: .rihtimHotKeyRecording, object: nil, queue: .main) { [weak self] n in
            self?.setSuspended((n.object as? Bool) ?? false)
        }
    }

    private func setSuspended(_ on: Bool) {
        guard on != suspended else { return }
        suspended = on
        if on {
            unregisterAll()
            current = []
        } else {
            let s = ConfigStore.shared.settings
            apply(toggle: s.toggleHotKey, search: s.searchHotKey, profile: s.profileHotKey)
        }
    }

    func apply(toggle: HotKeyDef?, search: HotKeyDef?, profile: HotKeyDef?) {
        let wanted = [toggle, search, profile]
        guard !suspended, wanted != current else { return }
        current = wanted
        unregisterAll()
        installHandlerIfNeeded()
        register(id: 1, toggle) { DockManager.shared.toggleAll(keyboard: true) }
        register(id: 2, search) { SearchController.shared.show() }
        register(id: 3, profile) {
            guard ConfigStore.shared.settings.profiles.count > 1 else { return }
            ConfigStore.shared.update { $0.switchToNextProfile() }
        }
    }

    func fire(_ id: UInt32) { actions[id]?() }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), rihtimHotKeyHandler, 1, &spec, nil, &handler)
        if status != noErr { NSLog("Rıhtım: InstallEventHandler failed (\(status))") }
    }

    private func register(id: UInt32, _ def: HotKeyDef?, _ action: @escaping () -> Void) {
        guard let def, def.keyCode != 0 || def.modifiers != 0 else { return }
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: DockHotKeys.signature, id: id)
        let status = RegisterEventHotKey(def.keyCode, def.modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs.append(ref)
            actions[id] = action
        } else {
            NSLog("Rıhtım: hot key \(id) (key \(def.keyCode), mods \(def.modifiers)) could not be registered (\(status)); another app may own it")
        }
    }

    private func unregisterAll() {
        for r in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
        actions.removeAll()
    }
}

private func rihtimHotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?, _ user: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hkID = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
    guard status == noErr, hkID.signature == DockHotKeys.signature else { return OSStatus(eventNotHandledErr) }
    let id = hkID.id
    DispatchQueue.main.async { DockHotKeys.shared.fire(id) }
    return noErr
}
