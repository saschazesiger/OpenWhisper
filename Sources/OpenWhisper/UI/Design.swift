import AppKit
import SwiftUI

// The building blocks of the window. Light and dark both come from the
// system's own colours; only the accents are the app's.

enum Tone {
    static let page = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let line = Color(nsColor: .separatorColor)
}

// ---------------------------------------------------------------- Page

struct Page<Content: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 25, weight: .bold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 40)
            .padding(.bottom, 34)
            .frame(maxWidth: .infinity)
        }
    }
}

struct Card<Content: View>: View {
    var title: String?
    var spacing: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(17)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tone.card)
                    .shadow(color: .black.opacity(0.05), radius: 6, y: 2))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.line.opacity(0.7), lineWidth: 1))
        }
    }
}

struct Row<Control: View>: View {
    var title: String
    var help: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                if let help {
                    Text(help).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
        .toggleStyle(.switch)
    }
}

struct ToggleRow: View {
    var title: String
    var help: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(title: title, help: help) { Toggle(title, isOn: $isOn).labelsHidden() }
    }
}

// ---------------------------------------------------------------- Buttons

struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 17)
            .padding(.vertical, 8)
            .background(Capsule().fill(Theme.button))
            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1))
            .shadow(color: Theme.violet.opacity(isEnabled ? 0.35 : 0), radius: 7, y: 3)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.word, value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

struct QuietButton: ButtonStyle {
    @State private var isHot = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.15 : isHot ? 0.10 : 0.06)))
            .contentShape(Capsule())
            .onHover { isHot = $0 }
    }
}

extension ButtonStyle where Self == MainButton { static var main: MainButton { .init() } }
extension ButtonStyle where Self == QuietButton { static var quiet: QuietButton { .init() } }

/// Copies something and says so.
struct CopyButton: View {
    /// Asked for when it is clicked, so it is never an old one.
    var text: () -> String
    var title = tr("Copy", "Kopieren")
    @State private var isDone = false

    var body: some View {
        Button {
            Inserter.copy(text())
            withAnimation(Motion.word) { isDone = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation(Motion.word) { isDone = false } }
        } label: {
            Label(isDone ? tr("Copied", "Kopiert") : title, systemImage: isDone ? "checkmark" : "doc.on.doc")
                .contentTransition(.opacity)
        }
        .buttonStyle(.quiet)
    }
}

/// The same without words, for tight places.
struct CopyIcon: View {
    var text: String
    @State private var isDone = false
    @State private var isHot = false

    var body: some View {
        Button {
            Inserter.copy(text)
            withAnimation(Motion.word) { isDone = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation(Motion.word) { isDone = false } }
        } label: {
            Image(systemName: isDone ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isDone ? AnyShapeStyle(Theme.mint) : AnyShapeStyle(isHot ? .primary : .secondary))
                .frame(width: 27, height: 27)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(isHot ? 0.10 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHot = $0 }
        .help(tr("Copy", "Kopieren"))
        .accessibilityLabel(isDone ? tr("Copied", "Kopiert") : tr("Copy", "Kopieren"))
    }
}

// ---------------------------------------------------------------- Bits

struct KeyCap: View {
    var text: String
    var size: CGFloat = 13

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .padding(.horizontal, size * 0.65)
            .padding(.vertical, size * 0.32)
            .background(RoundedRectangle(cornerRadius: size * 0.48, style: .continuous).fill(Tone.card)
                .shadow(color: .black.opacity(0.18), radius: 1, y: 1))
            .overlay(RoundedRectangle(cornerRadius: size * 0.48, style: .continuous).strokeBorder(Tone.line, lineWidth: 1))
    }
}

struct CodeBlock: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .padding(.trailing, 34)
            .overlay(alignment: .topTrailing) { CopyIcon(text: text).padding(6) }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Tone.line.opacity(0.6), lineWidth: 1))
    }
}

/// Something that needs attention, with the way to fix it.
struct Attention<Action: View>: View {
    var symbol: String
    var color: Color = .orange
    var title: String
    var text: String
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(Circle().fill(color.opacity(0.15)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { action }.padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.28), lineWidth: 1))
    }
}

/// Places things one after the other and starts a new line when full.
struct Flow: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + line))
    }
}

extension TimeInterval {
    var asDuration: String {
        let total = Int(rounded())
        return total >= 60 ? String(format: "%d:%02d min", total / 60, total % 60) : "\(total) s"
    }
}
