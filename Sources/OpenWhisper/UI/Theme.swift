import AppKit
import SwiftUI

// Colours and materials. Everything comes from the logo: a night-blue tile,
// and one bar that runs from violet to sky.

enum Theme {
    static let violet = Color(red: 0.55, green: 0.47, blue: 0.98)
    static let lavender = Color(red: 0.77, green: 0.71, blue: 0.99)
    static let sky = Color(red: 0.22, green: 0.74, blue: 0.97)
    static let indigo = Color(red: 0.12, green: 0.11, blue: 0.29)
    static let night = Color(red: 0.035, green: 0.045, blue: 0.10)
    static let amber = Color(red: 0.99, green: 0.72, blue: 0.32)
    static let coral = Color(red: 0.98, green: 0.45, blue: 0.46)
    static let mint = Color(red: 0.36, green: 0.86, blue: 0.68)

    static let voice = LinearGradient(colors: [lavender, sky], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let button = LinearGradient(colors: [Color(red: 0.60, green: 0.51, blue: 1.0), Color(red: 0.46, green: 0.40, blue: 0.96)],
                                       startPoint: .top, endPoint: .bottom)
    static let tile = LinearGradient(colors: [Color(red: 0.216, green: 0.188, blue: 0.639), Color(red: 0.118, green: 0.106, blue: 0.294),
                                              Color(red: 0.043, green: 0.067, blue: 0.125)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static let ring = Gradient(colors: [violet.opacity(0.9), sky, lavender, violet.opacity(0.15), sky.opacity(0.25), violet.opacity(0.9)])
}

/// How things move. A few springs, used everywhere, so that all of it feels
/// like the same material.
enum Motion {
    static let morph = Animation.spring(response: 0.42, dampingFraction: 0.78)
    static let word = Animation.spring(response: 0.36, dampingFraction: 0.84)
    static let soft = Animation.easeOut(duration: 0.28)
    static let still = Animation.easeOut(duration: 0.12)
}

/// "Reduce motion" in the system settings. Then things fade, and nothing
/// moves but the voice itself.
extension EnvironmentValues {
    private struct CalmKey: EnvironmentKey { static let defaultValue = false }
    var isCalm: Bool { get { self[CalmKey.self] } set { self[CalmKey.self] = newValue } }

    var wantsCalm: Bool {
        // Build machines have it switched on, and would only ever show half.
        accessibilityReduceMotion && ProcessInfo.processInfo.environment["OPENWHISPER_MOTION"] == nil
    }
}

/// The blur behind the bar and the card, always dark.
struct Glass: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var dark = true

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        if dark { view.appearance = NSAppearance(named: .vibrantDark) }
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
}

/// The surface of the bar and the card.
struct GlassBackground<S: InsettableShape>: View {
    var shape: S
    var tint = 0.80

    var body: some View {
        ZStack {
            Glass().clipShape(shape)
            shape.fill(LinearGradient(colors: [Theme.indigo.opacity(tint * 0.92), Theme.night.opacity(tint + 0.08)],
                                      startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.07)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
    }
}

/// Comes out of a blur, goes back into one.
struct BlurIn: ViewModifier {
    var hidden: Bool
    var scale: CGFloat = 0.8
    var offset: CGFloat = 0
    var blur: CGFloat = 6
    var anchor: UnitPoint = .center

    func body(content: Content) -> some View {
        content
            .scaleEffect(hidden ? scale : 1, anchor: anchor)
            .blur(radius: hidden ? blur : 0)
            .opacity(hidden ? 0 : 1)
            .offset(y: hidden ? offset : 0)
    }
}

extension AnyTransition {
    static func blurIn(scale: CGFloat = 0.8, offset: CGFloat = 0, blur: CGFloat = 6, anchor: UnitPoint = .center) -> AnyTransition {
        .modifier(active: BlurIn(hidden: true, scale: scale, offset: offset, blur: blur, anchor: anchor),
                  identity: BlurIn(hidden: false, scale: scale, offset: offset, blur: blur, anchor: anchor))
    }
}
