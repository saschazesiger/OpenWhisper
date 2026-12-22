import Foundation

// The languages offered in the settings. Gemini hears many more on its own
// ("automatic"). Naming one makes short sentences more reliable.

struct SpokenLanguage: Identifiable, Hashable {
    /// BCP-47, as Gemini wants it. Empty means automatic.
    let id: String
    /// The name in the language itself.
    let name: String

    static let automatic = SpokenLanguage(id: "", name: "")

    static let all: [SpokenLanguage] = [
        .init(id: "de-DE", name: "Deutsch"), .init(id: "en-US", name: "English"),
        .init(id: "fr-FR", name: "Français"), .init(id: "it-IT", name: "Italiano"),
        .init(id: "es-ES", name: "Español"), .init(id: "pt-PT", name: "Português"),
        .init(id: "nl-NL", name: "Nederlands"), .init(id: "sv-SE", name: "Svenska"),
        .init(id: "da-DK", name: "Dansk"), .init(id: "nb-NO", name: "Norsk"),
        .init(id: "fi-FI", name: "Suomi"), .init(id: "pl-PL", name: "Polski"),
        .init(id: "cs-CZ", name: "Čeština"), .init(id: "ru-RU", name: "Русский"),
        .init(id: "uk-UA", name: "Українська"), .init(id: "tr-TR", name: "Türkçe"),
        .init(id: "ar-EG", name: "العربية"), .init(id: "hi-IN", name: "हिन्दी"),
        .init(id: "ja-JP", name: "日本語"), .init(id: "ko-KR", name: "한국어"),
        .init(id: "zh-CN", name: "中文"),
    ]

    static func find(_ id: String) -> SpokenLanguage { all.first { $0.id == id } ?? .automatic }

    /// The language of this Mac, if it is one of the list.
    static func ofSystem(_ preferred: [String] = Locale.preferredLanguages) -> SpokenLanguage {
        // The whole code: Filipino is "fil", and its first two letters are Finnish.
        guard let first = preferred.first?.lowercased().split(separator: "-").first else { return .automatic }
        return all.first { $0.id.hasPrefix(first + "-") } ?? .automatic
    }

    /// What version 1 stored.
    static func fromOldName(_ name: String) -> SpokenLanguage? {
        let old = [
            "auto": "", "english": "en-US", "german": "de-DE", "french": "fr-FR", "italian": "it-IT",
            "spanish": "es-ES", "portuguese": "pt-PT", "dutch": "nl-NL", "swedish": "sv-SE",
            "danish": "da-DK", "norwegian": "nb-NO", "finnish": "fi-FI", "polish": "pl-PL",
            "czech": "cs-CZ", "russian": "ru-RU", "ukrainian": "uk-UA", "turkish": "tr-TR",
            "arabic": "ar-EG", "hindi": "hi-IN", "japanese": "ja-JP", "korean": "ko-KR", "chinese": "zh-CN",
        ]
        return old[name].map(find)
    }
}

/// Names and terms Gemini should spell correctly, as they are typed in the
/// settings: one line, separated by commas.
enum Vocabulary {
    static let maximum = 1_000

    static func parse(_ text: String) -> [String] {
        var words: [String] = []
        var known: Set<String> = []
        for part in text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }) {
            let word = part.trimmingCharacters(in: .whitespaces)
            guard !word.isEmpty, word.count <= 80, words.count < maximum, known.insert(word.lowercased()).inserted else { continue }
            words.append(word)
        }
        return words
    }

    static func text(_ words: [String]) -> String { words.joined(separator: ", ") }
}
