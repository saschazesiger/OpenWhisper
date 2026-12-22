import SwiftUI

// The few things the system does not bring along.

/// The one button that matters on a screen.
struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.onInk)
            .padding(.horizontal, 18)
            .frame(minWidth: 88, minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.ink))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.3)
            .contentShape(Rectangle())
    }
}

/// A link: text that can be clicked.
struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Link(configuration: configuration)
    }

    private struct Link: View {
        var configuration: Configuration
        @State private var isHot = false

        var body: some View {
            configuration.label
                .foregroundStyle(isHot || configuration.isPressed ? .primary : .secondary)
                .contentShape(Rectangle())
                .onHover { isHot = $0 }
        }
    }
}

extension ButtonStyle where Self == MainButton { static var main: MainButton { .init() } }
extension ButtonStyle where Self == QuietButton { static var quiet: QuietButton { .init() } }

/// The name of a key, the way it is printed on it.
struct KeyCap: View {
    var text: String
    var size: CGFloat = 13

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .medium))
            .padding(.horizontal, size * 0.55)
            .padding(.vertical, size * 0.2)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.1)))
    }
}

/// All there is to know: "Hold ⌘ right, speak, let go."
struct HowTo: View {
    @EnvironmentObject var preferences: Preferences
    var size: CGFloat = 15

    var body: some View {
        HStack(spacing: 0) {
            Text(tr("Hold", "Halte")).padding(.trailing, size * 0.4)
            KeyCap(text: preferences.hotkey.label, size: size).padding(.trailing, 2)
            Text(tr(", speak, let go.", ", sprich, lass los."))
        }
        .font(.system(size: size))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// The name of a setting, and below it what it does, where that is not clear.
struct RowLabel: View {
    var title: String
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let help {
                Text(help)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Something is missing or waiting: one line, and what to do about it.
struct Notice<Actions: View>: View {
    var text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 16) {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
    }
}

extension TimeInterval {
    var asDuration: String {
        let total = Int(rounded())
        return total >= 60 ? String(format: "%d:%02d min", total / 60, total % 60) : "\(total) s"
    }
}

/// The addresses the app links to.
enum Web {
    static let geminiKey = URL(string: "https://aistudio.google.com/apikey")!
    static let server = URL(string: "https://github.com/saschazesiger/OpenWhisper/blob/main/litellm/README.md")!
    static let help = URL(string: "https://github.com/saschazesiger/OpenWhisper/blob/main/docs/TROUBLESHOOTING.md")!
}
