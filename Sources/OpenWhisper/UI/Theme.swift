import AppKit
import SwiftUI

// Black, white and grey. Colour appears in two places only: green when
// something worked, orange when something is wrong.

enum Theme {
    /// The one button that matters on a screen.
    static let ink = Color(nsColor: shade(light: 0x18181B, dark: 0xFAFAFA))
    static let onInk = Color(nsColor: shade(light: 0xFFFFFF, dark: 0x09090B))

    static let page = Color(nsColor: .windowBackgroundColor)
    static let good = Color(nsColor: .systemGreen)
    static let bad = Color(nsColor: .systemOrange)

    /// The bar and the card lie on top of other apps, so they look the same
    /// in light and dark.
    static let bar = Color(.sRGB, red: 28 / 255, green: 28 / 255, blue: 30 / 255, opacity: 0.97)

    private static func shade(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return color(isDark ? dark : light)
        }
    }

    private static func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// How things move: they glide to a new place and fade in and out. Nothing
/// bounces.
enum Motion {
    static let glide = Animation.easeInOut(duration: 0.2)
    static let fade = Animation.easeOut(duration: 0.15)
}

/// "Reduce motion" in the system settings. Then things only fade, and nothing
/// moves but the voice itself.
extension EnvironmentValues {
    private struct CalmKey: EnvironmentKey { static let defaultValue = false }
    var isCalm: Bool { get { self[CalmKey.self] } set { self[CalmKey.self] = newValue } }

    var wantsCalm: Bool {
        // Build machines have it switched on, and would only ever show half.
        accessibilityReduceMotion && ProcessInfo.processInfo.environment["OPENWHISPER_MOTION"] == nil
    }
}

/// The surface of the bar and the card.
struct Surface<S: InsettableShape>: View {
    var shape: S
    /// The thin line needs a brighter edge to be found on a dark desktop.
    var edge = 0.1

    var body: some View {
        shape.fill(Theme.bar)
            .overlay(shape.strokeBorder(.white.opacity(edge), lineWidth: 1))
    }
}
