import AppKit

/// OWNER: UI agent (D). 1024×1024 app icon drawn in code (build.sh calls --render-icon).
enum AppIcon {
    static func renderPNG(to url: URL) -> Bool { false }
}
