import AppKit

/// OWNER: UI agent (D). Every visual constant lives here so dock, grid and settings match.
enum Theme {
    /// Background for a dock panel (glass / solid / clear per settings), corner radius applied.
    static func makeDockBackground() -> NSView { NSVisualEffectView() }
    /// Background for the folder grid / shelf / search panels.
    static func makePanelBackground() -> NSView { NSVisualEffectView() }
    static var dockCornerRadius: CGFloat { 18 }
    static var panelCornerRadius: CGFloat { 14 }
    static var labelFont: NSFont { .systemFont(ofSize: 11, weight: .medium) }
    static var labelColor: NSColor { .labelColor }
    static var hoverColor: NSColor { NSColor.labelColor.withAlphaComponent(0.12) }
    static var appearance: NSAppearance? { nil }
}
