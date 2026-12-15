import AppKit
import SwiftUI

extension Color {
    /// Homerun's tint: the teal of the app icon and the service's setup pages (PageLayout.swift in
    /// homerun-service), #0A8A84 in light mode and #3FD4C8 in dark mode.
    static let homerun = Color(nsColor: NSColor(name: "HomerunTint") { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return dark ? NSColor(srgbRed: 0x3F / 255, green: 0xD4 / 255, blue: 0xC8 / 255, alpha: 1)
                    : NSColor(srgbRed: 0x0A / 255, green: 0x8A / 255, blue: 0x84 / 255, alpha: 1)
    })
}
