import Foundation

// The text on the live card, word by word.
//
// The server sends the whole sentence again every time it hears another
// word. Drawing that as one string would make the card flicker. Here the new
// sentence is compared with the old one, so a word that stays keeps its
// identity, glides to its new place, and only real changes are animated.

struct Word: Equatable, Identifiable {
    let id: Int
    var text: String
    /// Line breaks in front of the word: 0 in running text, 1 for a new
    /// line, 2 for a new paragraph.
    var breaks: Int
}

enum Words {
    /// Splits on white space and remembers the line breaks in between.
    static func split(_ text: String) -> [(text: String, breaks: Int)] {
        var result: [(String, Int)] = []
        var current = ""
        var breaks = 0
        for character in text {
            if character.isWhitespace {
                if !current.isEmpty {
                    result.append((current, breaks))
                    current = ""
                    breaks = 0
                }
                if character.isNewline { breaks = min(2, breaks + 1) }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { result.append((current, breaks)) }
        if !result.isEmpty { result[0].1 = 0 }
        return result
    }

    static func count(_ text: String) -> Int { split(text).count }

    /// What makes two words the same word: letters and digits, ignoring case
    /// and punctuation. "hallo" becoming "Hallo," is not a new word.
    static func key(_ word: String) -> String {
        let bare = word.lowercased().filter { $0.isLetter || $0.isNumber }
        return bare.isEmpty ? word : bare
    }

    static func keys(_ text: String) -> [String] { split(text).map { key($0.text) } }
}

/// Keeps the identity of words while the sentence around them changes.
struct WordTracker {
    private(set) var words: [Word] = []
    private var next = 0

    mutating func reset() { words = [] }

    mutating func update(to text: String) {
        let fresh = Words.split(text)
        let new = fresh.map { Words.key($0.text) }
        let old = words.map { Words.key($0.text) }

        // Dictation almost only grows at the end, so most of the work is
        // done by two cheap loops.
        var head = 0
        while head < min(old.count, new.count), old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < min(old.count, new.count) - head,
              old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }

        var source = [Int?](repeating: nil, count: new.count)
        for index in 0..<head { source[index] = index }
        for index in 0..<tail { source[new.count - 1 - index] = old.count - 1 - index }

        let oldMiddle = Array(old[head..<(old.count - tail)])
        let newMiddle = Array(new[head..<(new.count - tail)])
        // The exact comparison is quadratic at worst. A middle this large is
        // a rewritten text, and there the old words have no meaning anyway.
        if !oldMiddle.isEmpty, !newMiddle.isEmpty, oldMiddle.count * newMiddle.count < 400_000 {
            for (before, after) in Self.matches(oldMiddle, newMiddle) {
                source[head + after] = head + before
            }
        }

        words = fresh.enumerated().map { index, item in
            if let from = source[index] {
                return Word(id: words[from].id, text: item.text, breaks: item.breaks)
            }
            next += 1
            return Word(id: next, text: item.text, breaks: item.breaks)
        }
    }

    /// Pairs of positions that belong together, in order.
    private static func matches(_ old: [String], _ new: [String]) -> [(Int, Int)] {
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        let kept = old.indices.filter { !removed.contains($0) }
        let filled = new.indices.filter { !inserted.contains($0) }
        return Array(zip(kept, filled))
    }
}

/// Cleans the live preview on the Mac, while the sentence is still being
/// spoken. The real clean-up is done by Gemini when the key is released; this
/// only makes the obvious noise disappear at once.
enum Tidy {
    /// Sounds, never words. "um" is missing on purpose: it is a filler in
    /// English and an everyday word in German.
    private static let fillers: Set<String> = [
        "äh", "ähm", "ähh", "ähhm", "ähem", "öh", "öhm", "ehm", "hm", "hmm", "mhm",
        "uh", "uhm", "erm", "euh",
    ]

    static func isFiller(_ word: String) -> Bool { fillers.contains(Words.key(word)) }

    /// Without filler sounds. Nothing else is touched.
    static func fillersRemoved(_ text: String) -> String {
        rebuild(Words.split(text).filter { !isFiller($0.text) }, from: text)
    }

    /// Without filler sounds and without stuttered repetitions.
    static func preview(_ text: String) -> String {
        var result: [(text: String, breaks: Int)] = []
        for item in Words.split(text) where !isFiller(item.text) {
            if let last = result.last, item.breaks == 0,
               Words.key(last.text) == Words.key(item.text),
               // "die, die" is grammar. "die die" is a stutter.
               last.text.last?.isPunctuation != true,
               Words.key(item.text).contains(where: \.isLetter) {
                result[result.count - 1].text = item.text
                continue
            }
            result.append(item)
        }
        return rebuild(result, from: text)
    }

    private static func rebuild(_ words: [(text: String, breaks: Int)], from original: String) -> String {
        guard var text = words.first?.text else { return "" }
        // The sentence keeps its capital letter when its first word goes.
        if original.trimmingCharacters(in: .whitespacesAndNewlines).first?.isUppercase == true,
           let first = text.first, first.isLowercase {
            text = first.uppercased() + text.dropFirst()
        }
        for word in words.dropFirst() {
            text += word.breaks == 0 ? " " : String(repeating: "\n", count: word.breaks)
            text += word.text
        }
        return text
    }
}

/// Decides whether the cleaned text can be trusted.
///
/// SMART mode is allowed to remove words, and sometimes it removes too many:
/// it can lose a clause, or take a dictated sentence for an instruction. The
/// live preview heard every word, so the two are compared before anything is
/// inserted.
enum Plausibility {
    enum Doubt: String { case empty, shrunk, endMissing, obeyed }

    /// SMART carries out spoken editing commands, and Google offers no switch
    /// against it. "Lösch bitte die alte Datei" in a message to a colleague
    /// is not meant for the app. If such a word was heard and is gone from
    /// the result, it was obeyed instead of written down.
    private static let commands = [
        "lösch", "streich", "entfern", "formulier", "umformulier", "formatier", "ignorier",
        "übersetz", "delet", "remov", "eras", "rewrit", "rephras", "ignor", "translat", "format",
    ]

    static func doubt(heard: String, cleaned: String) -> Doubt? {
        let spoken = Words.keys(Tidy.preview(heard))
        let written = Words.keys(cleaned)
        guard !spoken.isEmpty else { return nil }
        if written.isEmpty { return .empty }
        if spoken.count >= 8, Double(written.count) < Double(spoken.count) * 0.4 { return .shrunk }

        for stem in commands where spoken.contains(where: { $0.hasPrefix(stem) }) {
            let stays = written.contains { $0.contains(stem) || $0.contains("ge" + stem) }
            if !stays { return .obeyed }
        }

        // The end of a dictation is what gets lost most often. If not one of
        // the last meaningful words arrived, something is missing.
        guard spoken.count >= 10 else { return nil }
        let ending = spoken.suffix(8).filter { $0.count >= 4 }.suffix(5)
        guard ending.count >= 3 else { return nil }
        let stems = Set(written.map { String($0.prefix(4)) })
        return ending.contains { stems.contains(String($0.prefix(4))) } ? nil : .endMissing
    }
}
