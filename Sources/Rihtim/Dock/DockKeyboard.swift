import AppKit

/// Keyboard use of a dock opened with the hot key. Pure part, tested by DockSelfTest.
enum DockKeys {
    enum Action: Equatable {
        case step(Int), jump(String), open, remove, close, switchDock(Int), undo
    }

    /// nil = not ours. Arrows follow the dock's direction.
    static func action(keyCode: UInt16, characters: String, flags: NSEvent.ModifierFlags, vertical: Bool) -> Action? {
        if flags.contains(.command) { return characters.lowercased() == "z" ? .undo : nil }
        guard flags.isDisjoint(with: [.control, .option]) else { return nil }
        switch keyCode {
        case 123: return vertical ? nil : .step(-1)
        case 124: return vertical ? nil : .step(1)
        case 125: return vertical ? .step(1) : nil
        case 126: return vertical ? .step(-1) : nil
        case 36, 76, 49: return .open       // Return, Enter, Space
        case 51, 117: return .remove        // ⌫, ⌦
        case 53: return .close              // Esc
        case 48: return .switchDock(flags.contains(.shift) ? -1 : 1)
        default:
            guard let c = characters.unicodeScalars.first, CharacterSet.alphanumerics.contains(c) else { return nil }
            return .jump(characters)
        }
    }

    /// Next selectable index in the direction of `delta`; stays put at the ends.
    static func step(_ selectable: [Bool], from: Int?, by delta: Int) -> Int? {
        guard let from else { return delta > 0 ? selectable.firstIndex(of: true) : selectable.lastIndex(of: true) }
        var i = from + delta
        while selectable.indices.contains(i) {
            if selectable[i] { return i }
            i += delta
        }
        return from
    }

    /// Next name after `from` (wrapping) that starts with `text`.
    static func jump(_ names: [String], _ selectable: [Bool], from: Int?, to text: String) -> Int? {
        let n = names.count, key = plain(text)
        guard n > 0, !key.isEmpty else { return nil }
        let start = (from ?? -1) + 1
        return (0..<n).map { (start + $0) % n }.first { selectable[$0] && plain(names[$0]).hasPrefix(key) }
    }

    /// "Çizim", "İş", "ışık" are found with c, i, i.
    private static func plain(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US")).replacingOccurrences(of: "ı", with: "i")
    }
}
