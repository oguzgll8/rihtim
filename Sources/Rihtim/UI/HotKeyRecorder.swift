import AppKit
import Carbon.HIToolbox
import SwiftUI

extension Notification.Name {
    /// Posted by the shortcut recorder: `object` is `true` while recording, `false` after.
    /// DockManager should unregister its global hot keys while recording so the current
    /// combination can be pressed again (and re-register on `false` / settings change).
    static let rihtimHotKeyRecording = Notification.Name("RihtimHotKeyRecording")
}

/// Carbon modifier masks (same values as Carbon's cmdKey / shiftKey / optionKey / controlKey).
enum HotKeyFormat {
    static let cmd: UInt32 = UInt32(cmdKey)
    static let shift: UInt32 = UInt32(shiftKey)
    static let option: UInt32 = UInt32(optionKey)
    static let control: UInt32 = UInt32(controlKey)

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= cmd }
        if flags.contains(.shift) { m |= shift }
        if flags.contains(.option) { m |= option }
        if flags.contains(.control) { m |= control }
        return m
    }

    static func eventModifiers(from carbon: UInt32) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbon & cmd != 0 { f.insert(.command) }
        if carbon & shift != 0 { f.insert(.shift) }
        if carbon & option != 0 { f.insert(.option) }
        if carbon & control != 0 { f.insert(.control) }
        return f
    }

    /// "⌥⌘D" style text, modifier order like macOS menus (⌃⌥⇧⌘).
    static func string(_ hk: HotKeyDef?) -> String {
        guard let hk else { return "" }
        return modifierString(hk.modifiers) + keyName(hk.keyCode)
    }

    static func modifierString(_ m: UInt32) -> String {
        var s = ""
        if m & control != 0 { s += "⌃" }
        if m & option != 0 { s += "⌥" }
        if m & shift != 0 { s += "⇧" }
        if m & cmd != 0 { s += "⌘" }
        return s
    }

    /// Key equivalent for an NSMenuItem (lowercase character), "" if not representable.
    static func menuKeyEquivalent(_ hk: HotKeyDef?) -> String {
        guard let hk else { return "" }
        if let special = specialKeyEquivalents[Int(hk.keyCode)] { return special }
        let name = keyName(hk.keyCode)
        if functionKeys.contains(Int(hk.keyCode)), let n = Int(name.dropFirst()), let u = UnicodeScalar(NSF1FunctionKey + n - 1) {
            return String(Character(u))
        }
        return name.count == 1 ? name.lowercased() : ""
    }

    private static let specialNames: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: L("Boşluk", "Space"), kVK_Delete: "⌫",
        kVK_Escape: "⎋", kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘",
        kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Help: "?⃝",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let specialKeyEquivalents: [Int: String] = [
        kVK_Space: " ", kVK_Return: "\r", kVK_Tab: "\t", kVK_Escape: "\u{1b}",
    ]

    static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    /// Printable keys are translated with the current keyboard layout (Turkish F/Q, US…).
    static func keyName(_ keyCode: UInt32) -> String {
        if let s = specialNames[Int(keyCode)] { return s }
        if let s = translate(keyCode), !s.isEmpty { return s.uppercased(with: Locale(identifier: Lang.isTurkish ? "tr" : "en")) }
        return "#\(keyCode)"
    }

    private static func translate(_ keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() ??
                TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

/// Click, then press a combination (needs ⌘, ⌥ or ⌃ — or a function key). Esc cancels,
/// ⌫ alone clears. Looks like a rounded "token" field, similar to System Settings.
final class HotKeyRecorderView: NSView {
    var hotKey: HotKeyDef? { didSet { needsDisplay = true; invalidateIntrinsicContentSize() } }
    var onChange: ((HotKeyDef?) -> Void)?
    private(set) var isRecording = false { didSet { needsDisplay = true } }
    private var pendingModifiers: NSEvent.ModifierFlags = []

    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).fill()
    }
    override var intrinsicContentSize: NSSize { NSSize(width: 120, height: 24) }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityValue() -> Any? { isRecording ? L("Kısayola bas…", "Press shortcut…") : HotKeyFormat.string(hotKey) }
    override func accessibilityPerformPress() -> Bool { startRecording(); return true }

    override func mouseDown(with event: NSEvent) {
        if isRecording { stopRecording() } else { startRecording() }
    }

    func startRecording() {
        window?.makeFirstResponder(self)
        isRecording = true
        pendingModifiers = []
        NotificationCenter.default.post(name: .rihtimHotKeyRecording, object: true)
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        pendingModifiers = []
        NotificationCenter.default.post(name: .rihtimHotKeyRecording, object: false)
    }

    override func resignFirstResponder() -> Bool {
        stopRecording()
        return super.resignFirstResponder()
    }

    override func flagsChanged(with event: NSEvent) {
        guard isRecording else { return super.flagsChanged(with: event) }
        pendingModifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        needsDisplay = true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // ⌘-combinations arrive here first; capture them while recording.
        guard isRecording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        handle(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            if event.keyCode == UInt16(kVK_Space) || event.keyCode == UInt16(kVK_Return) { startRecording(); return }
            return super.keyDown(with: event)
        }
        handle(event)
    }

    /// Records a key event (also used by the UI self-test with a constructed NSEvent).
    func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let code = Int(event.keyCode)
        if flags.isEmpty && code == kVK_Escape { stopRecording(); return }
        if flags.isEmpty && (code == kVK_Delete || code == kVK_ForwardDelete) {
            set(nil); return
        }
        let hasRealModifier = !flags.intersection([.command, .option, .control]).isEmpty
        guard hasRealModifier || HotKeyFormat.functionKeys.contains(code) else {
            NSSound.beep()
            return
        }
        set(HotKeyDef(keyCode: UInt32(code), modifiers: HotKeyFormat.carbonModifiers(from: flags)))
    }

    private func set(_ hk: HotKeyDef?) {
        hotKey = hk
        stopRecording()
        onChange?(hk)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        (isRecording ? NSColor.controlAccentColor.withAlphaComponent(0.12) : NSColor.controlColor).setFill()
        path.fill()
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = isRecording ? 1.5 : 1
        path.stroke()

        let text: String
        let color: NSColor
        if isRecording {
            let mods = HotKeyFormat.modifierString(HotKeyFormat.carbonModifiers(from: pendingModifiers))
            text = pendingModifiers.isEmpty ? L("Kısayola bas…", "Press shortcut…") : mods
            color = .controlAccentColor
        } else if let hk = hotKey {
            text = HotKeyFormat.string(hk)
            color = .labelColor
        } else {
            text = L("Kaydetmek için tıkla", "Click to record")
            color = .placeholderTextColor
        }
        let font: NSFont = (hotKey != nil && !isRecording) ? .systemFont(ofSize: 13, weight: .medium) : .systemFont(ofSize: 12)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attrs)
        let p = NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        (text as NSString).draw(at: p, withAttributes: attrs)
    }
}

/// SwiftUI wrapper: recorder + clear (x) button.
struct HotKeyRecorder: View {
    @Binding var hotKey: HotKeyDef?
    /// What the shortcut does (VoiceOver).
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            HotKeyRecorderRepresentable(hotKey: $hotKey, title: title)
                .frame(width: 140, height: 24)
            Button {
                hotKey = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(L("Kısayolu kaldır", "Remove shortcut"))
            .accessibilityLabel(L("Kısayolu kaldır: \(title)", "Remove shortcut: \(title)"))
            .opacity(hotKey == nil ? 0 : 1)
            .disabled(hotKey == nil)
        }
        .fixedSize()
    }
}

struct HotKeyRecorderRepresentable: NSViewRepresentable {
    @Binding var hotKey: HotKeyDef?
    let title: String

    func makeNSView(context: Context) -> HotKeyRecorderView {
        let v = HotKeyRecorderView()
        v.hotKey = hotKey
        v.onChange = { hk in hotKey = hk }
        v.focusRingType = .exterior
        HotKeyRecorderRegistry.shared.add(v)
        return v
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HotKeyRecorderView, context: Context) -> CGSize? {
        CGSize(width: 140, height: 24)
    }

    func updateNSView(_ v: HotKeyRecorderView, context: Context) {
        if v.hotKey != hotKey { v.hotKey = hotKey }
        v.onChange = { hk in hotKey = hk }
        v.setAccessibilityLabel(title)
        v.needsDisplay = true
    }
}

/// Lets the UI self-test reach the live recorder views.
final class HotKeyRecorderRegistry {
    static let shared = HotKeyRecorderRegistry()
    private var views: [WeakBox] = []
    private struct WeakBox { weak var view: HotKeyRecorderView? }
    func add(_ v: HotKeyRecorderView) { views.append(WeakBox(view: v)) }
    var all: [HotKeyRecorderView] { views.compactMap(\.view) }
}
