import SwiftUI

// Everything that moves with the voice. These views draw sixty times a
// second, but only while somebody is speaking: they do not exist otherwise.

/// Smooth values between two frames. A reference on purpose: changing it
/// must not make SwiftUI build the view again.
private final class WaveState {
    var motion: WaveMotion
    var thinking = 0.0
    var last: Double?
    init(_ count: Int) { motion = WaveMotion(count: count) }
}

struct WaveBars: View {
    enum Source { case voice, thinking, level(Double) }

    private let source: Source
    private let count: Int
    private let barWidth: CGFloat
    private let gap: CGFloat
    private let height: CGFloat

    @State private var state: WaveState

    init(source: Source, count: Int = 17, barWidth: CGFloat = 2.6, gap: CGFloat = 2.8, height: CGFloat = 22) {
        self.source = source
        self.count = count
        self.barWidth = barWidth
        self.gap = gap
        self.height = height
        _state = State(initialValue: WaveState(count))
    }

    private var width: CGFloat { CGFloat(count) * (barWidth + gap) - gap }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
            Canvas { context, size in
                draw(context, size, timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ time: Double) {
        let delta = min(0.05, time - (state.last ?? time))
        state.last = time
        var level = 0.0
        var goal = 0.0
        switch source {
        case .voice: level = Double(Recorder.shared.meter.level)
        case .level(let fixed): level = fixed
        case .thinking: goal = 1
        }
        state.motion.step(level: level, time: time)
        state.thinking += (goal - state.thinking) * (1 - exp(-delta * 9))
        let calm = WaveMotion.thinking(count: count, time: time)

        var path = Path()
        for index in 0..<count {
            let value = state.motion.heights[index] * (1 - state.thinking) + calm[index] * state.thinking
            let bar = max(barWidth, CGFloat(value) * size.height)
            path.addRoundedRect(in: CGRect(x: CGFloat(index) * (barWidth + gap), y: (size.height - bar) / 2, width: barWidth, height: bar),
                                cornerSize: CGSize(width: barWidth / 2, height: barWidth / 2))
        }
        context.fill(path, with: .linearGradient(Gradient(colors: [.white, Theme.lavender, Theme.sky]),
                                                 startPoint: CGPoint(x: size.width * 0.2, y: 0),
                                                 endPoint: CGPoint(x: size.width * 0.8, y: size.height)))
    }
}

/// The line of light that runs around the bar and the card.
struct LightRing: View {
    var radius: CGFloat
    var width: CGFloat = 1.4
    var speed = 0.32
    var fixedLevel: Double?
    @State private var energy = Smooth()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let level = energy.follow(fixedLevel ?? Double(Recorder.shared.meter.level), time)
                let inset = 6.0 + width / 2
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                let path = Path(roundedRect: rect, cornerRadius: min(radius, rect.height / 2), style: .continuous)
                let shading = GraphicsContext.Shading.conicGradient(
                    Theme.ring, center: CGPoint(x: size.width / 2, y: size.height / 2), angle: .degrees(time * 360 * speed))
                var glow = context
                glow.addFilter(.blur(radius: 4 + 3 * level))
                glow.opacity = 0.25 + 0.6 * level
                glow.stroke(path, with: shading, lineWidth: width * 2.4)
                var line = context
                line.opacity = 0.55 + 0.45 * level
                line.stroke(path, with: shading, lineWidth: width)
            }
        }
        .padding(-6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Slow light inside the card, brighter with the voice.
struct Aurora: View {
    var fixedLevel: Double?
    @State private var energy = Smooth()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let level = energy.follow(fixedLevel ?? Double(Recorder.shared.meter.level), time)
                let blobs: [(Color, Double, Double, Double)] = [
                    (Theme.violet, 0.21, 0.0, 0.52), (Theme.sky, 0.17, 2.1, 0.44), (Theme.lavender, 0.13, 4.2, 0.36),
                ]
                for (color, speed, phase, reach) in blobs {
                    let x = size.width * (0.5 + 0.42 * sin(time * speed * 2 + phase))
                    let y = size.height * (0.98 + 0.12 * cos(time * speed * 2.6 + phase))
                    let radius = size.width * reach * (0.75 + 0.45 * level)
                    let rect = CGRect(x: x - radius, y: y - radius * 0.62, width: radius * 2, height: radius * 1.24)
                    var layer = context
                    layer.translateBy(x: rect.midX, y: rect.midY)
                    layer.scaleBy(x: 1, y: 0.62)
                    layer.fill(Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)),
                               with: .radialGradient(Gradient(colors: [color.opacity(0.16 + 0.26 * level), color.opacity(0)]),
                                                     center: .zero, startRadius: 0, endRadius: radius))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A band of light that passes over whatever it is laid on.
struct Shine: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
            GeometryReader { box in
                let cycle = 1.25
                let progress = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle) / cycle
                let width = max(120, box.size.width * 0.45)
                LinearGradient(colors: [.white.opacity(0), .white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width, height: box.size.height * 1.4)
                    .rotationEffect(.degrees(14))
                    .offset(x: -width + (box.size.width + width * 1.4) * progress, y: -box.size.height * 0.2)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A value that follows another one softly.
final class Smooth {
    private var value = 0.0
    private var last: Double?
    func follow(_ target: Double, _ time: Double) -> Double {
        let delta = min(0.05, max(0, time - (last ?? time)))
        last = time
        value += (target - value) * (1 - exp(-delta * (target > value ? 14 : 4)))
        return value
    }
}

/// A tick that draws itself.
struct Tick: View {
    var color = Theme.mint
    @State private var drawn: CGFloat = 0

    var body: some View {
        TickShape()
            .trim(from: 0, to: drawn)
            .stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            .onAppear { withAnimation(.easeOut(duration: 0.32).delay(0.04)) { drawn = 1 } }
            .accessibilityHidden(true)
    }
}

private struct TickShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.54))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.80))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.90, y: rect.minY + rect.height * 0.22))
        }
    }
}
