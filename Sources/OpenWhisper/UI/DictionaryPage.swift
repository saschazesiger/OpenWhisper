import SwiftUI

// Names and terms Gemini should know. A hint for listening, not a
// replacement list.

struct DictionaryPage: View {
    @EnvironmentObject var preferences: Preferences
    @State private var word = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        Page(title: AppSection.dictionary.title,
             subtitle: tr("Names, companies and technical terms that should be spelled correctly.",
                          "Namen, Firmen und Fachwörter, die richtig geschrieben werden sollen.")) {
            Card {
                HStack(spacing: 10) {
                    TextField(tr("Add a word or a name", "Wort oder Name hinzufügen"), text: $word)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .focused($isTyping)
                        .onSubmit(add)
                    Button(tr("Add", "Hinzufügen"), action: add).buttonStyle(.main)
                        .disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if preferences.vocabulary.isEmpty {
                    Text(tr("Still empty. Start with the names you dictate most.",
                            "Noch leer. Beginne mit den Namen, die du am häufigsten diktierst."))
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                } else {
                    Flow {
                        ForEach(preferences.vocabulary, id: \.self) { word in
                            WordChip(word: word) { withAnimation(Motion.word) { preferences.vocabulary.removeAll { $0 == word } } }
                                .transition(.blurIn(scale: 0.6))
                        }
                    }
                    .animation(Motion.word, value: preferences.vocabulary)
                }
            }
            if preferences.vocabulary.count > 40 {
                Attention(symbol: "text.badge.minus", title: tr("A short list works better", "Eine kurze Liste wirkt besser"),
                          text: tr("With many entries Gemini sometimes hears a listed word where another one was said. Keep only what really goes wrong.",
                                   "Bei vielen Einträgen hört Gemini manchmal ein Wort aus der Liste, obwohl ein anderes gesagt wurde. Behalte nur, was wirklich falsch ankommt.")) {}
            }
            Text(tr("Several at once: separate them with commas.", "Mehrere auf einmal: mit Komma trennen."))
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 4)
        }
    }

    private func add() {
        let fresh = word.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.count <= 80 }
        guard !fresh.isEmpty else { return }
        withAnimation(Motion.word) {
            for item in fresh where !preferences.vocabulary.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame })
                && preferences.vocabulary.count < 1_000 {
                preferences.vocabulary.insert(item, at: 0)
            }
        }
        word = ""
        isTyping = true
    }
}

private struct WordChip: View {
    var word: String
    var remove: () -> Void
    @State private var isHot = false

    var body: some View {
        HStack(spacing: 6) {
            Text(word).font(.system(size: 13, weight: .medium))
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .opacity(isHot ? 1 : 0.5)
                .accessibilityLabel(tr("Remove \(word)", "\(word) entfernen"))
        }
        .padding(.leading, 12).padding(.trailing, 9)
        .frame(height: 29)
        .background(Capsule().fill(Theme.violet.opacity(isHot ? 0.2 : 0.12)))
        .onHover { isHot = $0 }
    }
}
