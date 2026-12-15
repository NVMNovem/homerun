import AppKit

/// The Dock icon shows only while the window is open (plan decision). The bundle starts as an
/// accessory app (`LSUIElement`) and becomes a regular one while the window is on screen.
@MainActor
enum DockIcon {
    static func show() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    static func hide() {
        NSApp.setActivationPolicy(.accessory)
    }
}
