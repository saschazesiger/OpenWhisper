import AppKit
import SwiftUI

// The card above the bar. It shows what is being said while it is being
// said, and nothing else unless something is wrong.

struct LiveCard: View {
    var phase: Dictation.Phase
    var link: Utterance.Link
    var secondsLeft: Int?

    @Environment(\.isCalm) private var isCalm

    static let width: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .failed(let failure) = phase {
                message(FailureText(failure)).transition(.opacity)
            } else {
                LiveWords(live: Dictation.shared.live, isFinishing: phase == .finishing).transition(.opacity)
                if let remark {
                    Text(remark)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                        .monospacedDigit()
                        .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: Self.width, alignment: .leading)
        .background {
            Surface(shape: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        }
        .animation(isCalm ? Motion.fade : Motion.glide, value: phase)
        .animation(isCalm ? Motion.fade : Motion.glide, value: remark)
        .accessibilityElement(children: .contain)
    }

    /// The only two things worth knowing while speaking.
    private var remark: String? {
        guard phase.isListening else { return nil }
        if let secondsLeft { return tr("\(secondsLeft) s left", "Noch \(secondsLeft) s") }
        if link == .interrupted { return tr("No connection. Recording continues.", "Keine Verbindung. Die Aufnahme läuft weiter.") }
        return nil
    }

    private func message(_ text: FailureText) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Text(text.detail)
                .font(.system(size: 14))
                .lineSpacing(2)
                .foregroundStyle(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// ---------------------------------------------------------------- Words

private struct LiveWords: View {
    @ObservedObject var live: LiveText
    var isFinishing: Bool
    @Environment(\.isCalm) private var isCalm

    private static let metrics = CardLayout.Metrics(
        width: Double(LiveCard.width - 40), lineHeight: 25, space: WordRuler.space, paragraph: 9)
    private static let most = Double(5 * 25)

    var body: some View {
        let layout = CardLayout.make(live.words, Self.metrics, measure: { WordRuler.width($0) })
        let visible = min(Self.most, max(Self.metrics.lineHeight, layout.height))
        let scroll = layout.scroll(visible: visible)
        ZStack(alignment: .topLeading) {
            if live.words.isEmpty {
                Text(isFinishing ? tr("One moment …", "Einen Moment …") : tr("Go ahead", "Sprich einfach los"))
                    .font(WordRuler.font)
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(height: 25)
                    .transition(.opacity)
            }
            ZStack(alignment: .topLeading) {
                ForEach(layout.shown(visible: visible, lineHeight: Self.metrics.lineHeight)) { item in
                    WordView(item: item, isFresh: !live.isFinal && item.age < 3)
                        // A line that has left at the top is gone, not cut.
                        .opacity(item.y + 1 < scroll ? 0 : 1)
                        .transition(.opacity)
                        .offset(x: item.x, y: item.y)
                }
            }
            .offset(y: -scroll)
        }
        .frame(width: Self.metrics.width, height: visible, alignment: .topLeading)
        .animation(isCalm ? Motion.fade : Motion.glide, value: layout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(live.words.map(\.text).joined(separator: " "))
    }
}

private struct WordView: View {
    var item: CardLayout.Item
    var isFresh: Bool

    var body: some View {
        Text(item.text)
            .font(WordRuler.font)
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(.white.opacity(isFresh ? 0.65 : 0.96))
            .frame(width: ceil(item.width), height: 25, alignment: .leading)
            .animation(Motion.fade, value: isFresh)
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
