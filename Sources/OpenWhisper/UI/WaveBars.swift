import SwiftUI

// The bars that move with the voice. They draw sixty times a second, but only
// while somebody is speaking or a text is on its way: they do not exist
// otherwise.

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

    private static let count = 17
    private static let barWidth: CGFloat = 2.6
    private static let gap: CGFloat = 2.8
    private static let width = CGFloat(count) * (barWidth + gap) - gap

    var source: Source
    @State private var state = WaveState(WaveBars.count)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
            Canvas { context, size in
                draw(context, size, timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(width: Self.width, height: 22)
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
        let calm = WaveMotion.thinking(count: Self.count, time: time)

        var path = Path()
        for index in 0..<Self.count {
            let value = state.motion.heights[index] * (1 - state.thinking) + calm[index] * state.thinking
            let height = max(Self.barWidth, CGFloat(value) * size.height)
            let bar = CGRect(x: CGFloat(index) * (Self.barWidth + Self.gap), y: (size.height - height) / 2,
                             width: Self.barWidth, height: height)
            path.addRoundedRect(in: bar, cornerSize: CGSize(width: Self.barWidth / 2, height: Self.barWidth / 2))
        }
        context.fill(path, with: .color(.white))
    }
}
