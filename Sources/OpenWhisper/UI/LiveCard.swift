import AppKit
import SwiftUI

// The card above the bar. It shows what is being said while it is being
// said, and then how the clean-up settles into the final text.

struct LiveCard: View {
    var phase: Dictation.Phase
    var link: Utterance.Link
    var startedAt: Date

    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var stage: StageModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 480
    private let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            if case .failed(let failure) = phase {
                failureBody(FailureText(failure)).transition(.blurIn(scale: 0.96))
            } else {
                LiveWords(live: Dictation.shared.live, isFinishing: phase == .finishing)
                    .transition(.blurIn(scale: 0.96))
            }
        }
        .padding(.horizontal, 21)
        .padding(.top, 15)
        .padding(.bottom, 18)
        .frame(width: Self.width, alignment: .leading)
        .background {
            ZStack {
                GlassBackground(shape: shape)
                    .shadow(color: .black.opacity(0.42), radius: 26, y: 12)
                if isAlive, !reduceMotion {
                    Aurora(fixedLevel: stage.fixedLevel).clipShape(shape).transition(.opacity)
                    LightRing(radius: 24, width: 1.1, speed: 0.16, fixedLevel: stage.fixedLevel.map { $0 * 0.7 })
                        .transition(.opacity)
                }
            }
        }
        .animation(reduceMotion ? Motion.still : Motion.morph, value: phase)
        .accessibilityElement(children: .contain)
    }

    private var isAlive: Bool { phase.isBusy }

    // ------------------------------------------------------------ header

    private var header: some View {
        HStack(spacing: 7) {
            StateDot(color: tone.color, pulses: phase.isListening && !reduceMotion)
            Text(tone.text)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tone.color.opacity(0.95))
                .contentTransition(.opacity)
                .id(tone.text)
                .transition(.opacity)
            Spacer(minLength: 8)
            if phase.isListening {
                if case .listening(true) = phase {
                    Text(tr("hands-free", "freihändig")).foregroundStyle(.white.opacity(0.45))
                }
                Clock(startedAt: startedAt)
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .frame(height: 15)
        .animation(Motion.soft, value: tone.text)
    }

    private var tone: (text: String, color: Color) {
        switch phase {
        case .idle, .listening:
            switch link {
            case .connecting: return (tr("Recording", "Nimmt auf"), Theme.lavender)
            case .live: return (tr("Live", "Live"), Theme.lavender)
            case .interrupted:
                return (tr("Connection lost, still recording", "Verbindung weg, Aufnahme läuft weiter"), Theme.amber)
            }
        case .finishing:
            return (preferences.verbatim ? tr("One moment", "Einen Moment") : tr("Polishing", "Feinschliff"), Theme.sky)
        case .done(let receipt):
            guard receipt.result == .inserted else { return (tr("On the clipboard", "In der Zwischenablage"), Theme.mint) }
            return (receipt.app.map { tr("Inserted in \($0)", "Eingefügt in \($0)") } ?? tr("Inserted", "Eingefügt"), Theme.mint)
        case .failed(let failure):
            return (FailureText(failure).title, failure.canRetry ? Theme.coral : Theme.amber)
        }
    }

    private func failureBody(_ text: FailureText) -> some View {
        Text(text.detail)
            .font(.system(size: 14.5))
            .lineSpacing(3)
            .foregroundStyle(.white.opacity(0.88))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StateDot: View {
    var color: Color
    var pulses: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !pulses)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let wave = pulses ? (time * 0.8).truncatingRemainder(dividingBy: 1) : 0
            Circle().fill(color)
                .frame(width: 6, height: 6)
                .background {
                    Circle().stroke(color.opacity((1 - wave) * 0.7), lineWidth: 1.2)
                        .frame(width: 6 + 11 * wave, height: 6 + 11 * wave)
                        .opacity(pulses ? 1 : 0)
                }
        }
        .frame(width: 8, height: 8)
    }
}

/// Counts up, and in the last half minute down.
private struct Clock: View {
    var startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { timeline in
            let seconds = max(0, timeline.date.timeIntervalSince(startedAt))
            let left = GeminiLive.longestTake - seconds
            Text(left < 31 ? tr("\(Int(max(0, left))) s left", "noch \(Int(max(0, left))) s")
                           : String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60))
                .monospacedDigit()
                .foregroundStyle(left < 31 ? Theme.amber : .white.opacity(0.5))
        }
    }
}

// ---------------------------------------------------------------- Words

private struct LiveWords: View {
    @ObservedObject var live: LiveText
    var isFinishing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let metrics = CardLayout.Metrics(
        width: Double(LiveCard.width - 42), lineHeight: 25, space: WordRuler.space, paragraph: 9)
    private static let most = Double(5 * 25)

    var body: some View {
        let layout = CardLayout.make(live.words, Self.metrics, measure: { WordRuler.width($0) })
        let visible = min(Self.most, max(Self.metrics.lineHeight, layout.height))
        let scroll = layout.scroll(visible: visible)
        ZStack(alignment: .topLeading) {
            if live.words.isEmpty {
                Text(isFinishing ? tr("One moment …", "Einen Moment …") : tr("Go ahead, I'm listening", "Sprich einfach los"))
                    .font(WordRuler.font)
                    .foregroundStyle(.white.opacity(0.42))
                    .frame(height: 25)
                    .transition(.opacity)
            }
            ZStack(alignment: .topLeading) {
                ForEach(layout.shown(visible: visible, lineHeight: Self.metrics.lineHeight)) { item in
                    WordView(item: item, isFresh: !live.isFinal && item.age < 3, isPolished: live.polished.contains(item.id))
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .blurIn(scale: 0.86, offset: 7, blur: 5, anchor: .bottomLeading),
                            removal: .blurIn(scale: 0.7, offset: -5, blur: 7)))
                        .offset(x: item.x, y: item.y)
                }
            }
            .offset(y: -scroll)
        }
        .frame(width: Self.metrics.width, height: visible, alignment: .topLeading)
        .overlay {
            // Sweeps over the letters only, not over the space between them.
            if isFinishing, !reduceMotion {
                Shine().blendMode(.sourceAtop).transition(.opacity)
            }
        }
        .compositingGroup()
        .mask(fade(isScrolled: scroll > 0))
        .animation(reduceMotion ? Motion.still : Motion.word, value: layout)
        .animation(Motion.soft, value: isFinishing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(live.words.map(\.text).joined(separator: " "))
    }

    /// Text that has scrolled up fades instead of being cut.
    private func fade(isScrolled: Bool) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.white.opacity(isScrolled ? 0 : 1), .white], startPoint: .top, endPoint: .bottom)
                .frame(height: 24)
            Rectangle().fill(.white)
        }
        // Room for the blur of words that are just appearing.
        .padding(.horizontal, -12)
        .padding(.bottom, -8)
        .padding(.top, isScrolled ? 0 : -8)
    }
}

private struct WordView: View {
    var item: CardLayout.Item
    var isFresh: Bool
    var isPolished: Bool
    @State private var glow = false

    var body: some View {
        Text(item.text)
            .font(WordRuler.font)
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(glow ? Theme.lavender : .white.opacity(isFresh ? 0.62 : 0.96))
            .shadow(color: Theme.violet.opacity(glow ? 0.9 : 0), radius: 7)
            .frame(width: ceil(item.width), height: 25, alignment: .leading)
            .animation(.easeOut(duration: 0.45), value: isFresh)
            .onAppear { if isPolished { light() } }
            .onChange(of: isPolished) { if $0 { light() } }
    }

    private func light() {
        glow = true
        withAnimation(.easeOut(duration: 0.8).delay(0.25)) { glow = false }
    }
}

/// The width of a word in the card's typeface. Remembered, because the same
/// words are asked for again and again.
@MainActor
enum WordRuler {
    static let size: CGFloat = 16.5
    static let font = Font.system(size: size, weight: .medium)
    private static let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .medium)]
    private static var known: [String: Double] = [:]

    static let space = Double((" " as NSString).size(withAttributes: attributes).width)

    static func width(_ word: String) -> Double {
        if let width = known[word] { return width }
        if known.count > 5_000 { known.removeAll() }
        let width = Double((word as NSString).size(withAttributes: attributes).width) + 0.5
        known[word] = width
        return width
    }
}
