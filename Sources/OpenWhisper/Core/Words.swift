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
    /// No space in front: Chinese, Japanese and Thai are written without.
    var isGlued = false
}

enum Words {
    typealias Piece = (text: String, breaks: Int, isGlued: Bool)

    /// Splits on white space and remembers the line breaks in between.
    /// Where a language has no spaces, every character is a piece.
    static func split(_ text: String) -> [Piece] {
        var result: [Piece] = []
        var current = ""
        var breaks = 0
        var isGlued = false             // of the piece being collected
        var followsDirectly = false     // the last character was no space
        func flush() {
            guard !current.isEmpty else { return }
            result.append((current, breaks, isGlued))
            current = ""
            breaks = 0
        }
        for character in text {
            if character.isWhitespace {
                flush()
                if character.isNewline { breaks = min(2, breaks + 1) }
                followsDirectly = false
            } else if isSpaceless(character) {
                flush()
                result.append((String(character), breaks, followsDirectly && breaks == 0))
                breaks = 0
                followsDirectly = true
            } else if current.isEmpty, followsDirectly, character.isPunctuation, let last = result.indices.last {
                // A full stop never starts a line.
                result[last].text.append(character)
            } else {
                if current.isEmpty { isGlued = followsDirectly && !result.isEmpty }
                current.append(character)
                followsDirectly = true
            }
        }
        flush()
        if !result.isEmpty { result[0].breaks = 0; result[0].isGlued = false }
        return result
    }

    private static func isSpaceless(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value, value >= 0x0E00 else { return false }
        switch value {
        case 0x0E00...0x0EFF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F: return true
        default: return false
        }
    }

    static func count(_ text: String) -> Int { split(text).count }

    /// What makes two words the same word: letters and digits, ignoring case
    /// and punctuation. "hallo" becoming "Hallo," is not a new word.
    static func key(_ word: String) -> String {
        let bare = word.lowercased().replacingOccurrences(of: "ß", with: "ss").filter { $0.isLetter || $0.isNumber }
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
                return Word(id: words[from].id, text: item.text, breaks: item.breaks, isGlued: item.isGlued)
            }
            next += 1
            return Word(id: next, text: item.text, breaks: item.breaks, isGlued: item.isGlued)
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

    static func isFiller(_ word: String, english: Bool = false) -> Bool {
        let key = Words.key(word)
        return fillers.contains(key) || (english && (key == "um" || key == "umm"))
    }

    /// Without filler sounds. Nothing else is touched.
    static func fillersRemoved(_ text: String, english: Bool = false) -> String {
        rebuild(Words.split(text).filter { !isFiller($0.text, english: english) }, from: text)
    }

    /// Without filler sounds and without stuttered repetitions.
    static func preview(_ text: String, english: Bool = false) -> String {
        var result: [Words.Piece] = []
        for item in Words.split(text) where !isFiller(item.text, english: english) {
            if let last = result.last, item.breaks == 0, !item.isGlued,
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

    private static func rebuild(_ words: [Words.Piece], from original: String) -> String {
        guard var text = words.first?.text else { return "" }
        // The sentence keeps its capital letter when its first word goes.
        if original.trimmingCharacters(in: .whitespacesAndNewlines).first?.isUppercase == true,
           let first = text.first, first.isLowercase {
            text = first.uppercased() + text.dropFirst()
        }
        for word in words.dropFirst() {
            text += word.isGlued ? "" : word.breaks == 0 ? " " : String(repeating: "\n", count: word.breaks)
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
    enum Doubt: String { case empty, shrunk, gap, endMissing, obeyed }

    static func doubt(heard: String, cleaned: String) -> Doubt? {
        let all = Words.keys(Tidy.preview(heard))
        let written = Words.split(cleaned).flatMap { keysWithParts($0.text) }
        guard !all.isEmpty else { return nil }
        if written.isEmpty { return .empty }
        // "punkt" and "at" become signs in an address, and signs are no words.
        let spoken = all.filter { !signs.contains($0) }

        // Seven number words become one number, so they do not count.
        let countable = spoken.filter { !isQuantity($0) }
        if countable.count >= 8, !hasMarker(spoken), Double(written.count) < Double(countable.count) * 0.4 { return .shrunk }
        if countable.count >= 4, Double(written.count) < Double(countable.count) * 0.3 { return .shrunk }

        // A number at the end has to be there too, however it is written.
        if let last = spoken.suffix(3).last(where: { isNumber($0) && !articles.contains($0) }), last.count >= 3, !written.suffix(6).contains(where: isNumber) {
            return .endMissing
        }

        let stems = written.map(stem)
        if obeyed(spoken, written) { return .obeyed }

        let content = spoken.indices.filter { isContent(spoken[$0]) }
        if content.count >= 2, content.count < 6 {
            // Too short for the rules below. Something of it has to be there.
            let known = Set(stems)
            return content.contains { known.contains(stem(spoken[$0])) } || hasMarker(spoken) ? nil : .shrunk
        }
        guard content.count >= 6 else { return nil }

        // The longest stretch of meaningful words that has disappeared.
        // Somebody who corrects himself takes a few back, so it is given
        // more room there.
        var stays = aligned(content.map { stem(spoken[$0]) }, with: stems)
        // "Daten Blatt" may have become one word.
        let whole = Set(written)
        for (index, at) in content.enumerated() where !stays[index] {
            stays[index] = (at > 0 && whole.contains(spoken[at - 1] + spoken[at]))
                || (at + 1 < spoken.count && whole.contains(spoken[at] + spoken[at + 1]))
        }
        var first = 0
        for index in 0...content.count {
            if index < content.count, !stays[index] { continue }
            let missing = index - first
            if missing > 0 {
                let from = content[first]
                let to = min(spoken.count, (index < content.count ? content[index] : spoken.count) + 1)
                let isAtEnd = index == content.count
                if let marker = spoken[from..<to].lastIndex(where: markers.contains) {
                    // What comes after "nein" replaces what came before, so
                    // that part has to be in the text. "Falsch" and "Moment"
                    // are everyday words as well.
                    let after = content[first..<index].filter { $0 > marker }.count
                    if isAtEnd, after >= 3 { return .endMissing }
                    if missing >= 11 || after >= gapLimit { return .gap }
                } else {
                    // The end is what gets lost most often.
                    if isAtEnd, missing >= 3 { return .endMissing }
                    if missing >= gapLimit { return .gap }
                }
            }
            first = index + 1
        }
        return nil
    }

    /// One spoken sentence often has no more than four words with a meaning.
    private static let gapLimit = 4

    /// "anna.muster@beispiel.ch" is one word on paper and four when spoken.
    private static func keysWithParts(_ word: String) -> [String] {
        let whole = Words.key(word)
        guard !whole.isEmpty else { return [] }
        let parts = word.split { !$0.isLetter && !$0.isNumber }.map { Words.key(String($0)) }
        guard parts.count > 1, parts.contains(where: { $0.count > 1 && $0.contains(where: \.isLetter) }) else { return [whole] }
        return [whole] + parts
    }

    /// Which of the spoken words appear in the text, in order.
    private static func aligned(_ spoken: [String], with written: [String]) -> [Bool] {
        // The longest common subsequence, by the same means as the card.
        guard spoken.count * written.count < 4_000_000 else {
            let known = Set(written)
            return spoken.map(known.contains)
        }
        var stays = [Bool](repeating: true, count: spoken.count)
        for change in written.difference(from: spoken) {
            if case .remove(let offset, _, _) = change { stays[offset] = false }
        }
        // A word that only moved is not lost. Common ones do not count, or
        // they would hide a gap.
        let removed = spoken.indices.filter { !stays[$0] && spoken[$0].count >= 5 }
        let near = Set(written)
        for index in removed where near.contains(spoken[index]) { stays[index] = true }
        return stays
    }

    // ------------------------------------------------------------ commands

    /// SMART carries out spoken editing commands, and Google offers no switch
    /// against it. "Lösch bitte die alte Datei" in a message to a colleague
    /// is not meant for the app. If such a word was heard and is gone from
    /// the result, it was obeyed instead of written down.
    private static let commands: [(forms: Set<String>, stem: String)] = [
        (["lösch", "lösche", "löscht", "löschen"], "lösch"), (["streich", "streiche", "streicht", "streichen"], "streich|strich"),
        (["entfern", "entferne", "entfernt", "entfernen"], "entfern"), (["formulier", "formuliere", "formulieren"], "formulier"),
        (["umformulier", "umformulieren"], "formulier"), (["formatier", "formatiere", "formatieren"], "format"),
        (["ignorier", "ignoriere", "ignorieren"], "ignor"), (["übersetz", "übersetze", "übersetzen"], "übersetz"),
        (["delete"], "delet"), (["remove"], "remov"), (["erase"], "eras"), (["rewrite"], "rewrit"),
        (["rephrase"], "rephras"), (["ignore"], "ignor"), (["translate"], "translat"),
    ]

    private static func obeyed(_ spoken: [String], _ written: [String]) -> Bool {
        for (index, word) in spoken.enumerated() {
            guard let command = commands.first(where: { $0.forms.contains(word) }) else { continue }
            let stems = command.stem.split(separator: "|")
            if written.contains(where: { word in stems.contains { word.contains($0) } }) { continue }
            // "am Montag, nein warte, streich das, am Dienstag" is meant for
            // the app, and following it is right. Then the "nein" is gone too.
            if spoken[max(0, index - 4)..<index].contains(where: { markers.contains($0) && !written.contains($0) }) { continue }
            // "Lösch die Datei, nein, verschieb sie" takes the command back,
            // "löschen, äh, entfernen" replaces it.
            let next = spoken[(index + 1)..<min(spoken.count, index + 8)]
            if next.contains(where: { markers.contains($0) && !written.contains($0) }) { continue }
            // "ich meine", but not "meine Nachricht".
            if next.indices.dropFirst().contains(where: { ["ich meine", "i mean"].contains(next[$0 - 1] + " " + next[$0]) }) { continue }
            if next.prefix(2).contains(where: { other in
                commands.contains { $0.forms.contains(other) && $0.stem != command.stem } && written.contains(other)
            }) { continue }
            return true
        }
        return false
    }

    /// Words with which people take back what they just said.
    private static let markers: Set<String> = [
        "nein", "nee", "warte", "moment", "quatsch", "sorry", "falsch", "korrektur", "korrigiere", "vielmehr", "besser",
        "no", "wait", "actually", "scratch", "rather", "correction",
        "non", "pardon", "plutôt", "anzi", "scusa", "perdón", "mejor",
    ]

    private static let signs: Set<String> = [
        "punkt", "dot", "at", "ät", "slash", "schrägstrich", "unterstrich", "underscore", "bindestrich", "www",
        "point", "punto", "arobase", "chiocciola", "arroba", "barra",
    ]

    private static func hasMarker(_ words: [String]) -> Bool { words.contains(where: markers.contains) }

    // ------------------------------------------------------------ words

    /// The first letters: endings change when a sentence is tidied up.
    private static func stem(_ word: String) -> String { String(word.prefix(5)) }

    /// Words that carry meaning. Those that are in every sentence prove
    /// nothing, and numbers are written differently from how they are said.
    private static func isContent(_ word: String) -> Bool {
        word.count >= 4 && !common.contains(word) && !isQuantity(word)
    }

    private static let common: Set<String> = [
        "aber", "alle", "allem", "allen", "alles", "also", "andere", "anderen", "auch", "beim", "bitte", "dann", "dabei", "dafür",
        "damit", "dass", "dein", "deine", "deinen", "denn", "dich", "dies", "diese", "diesem", "diesen", "dieser", "dieses", "doch",
        "dort", "durch", "eben", "eigentlich", "eine", "einem", "einen", "einer", "eines", "einfach", "etwa", "etwas", "euch",
        "genau", "gibt", "habe", "haben", "habt", "halt", "hast", "hatte", "hatten", "heisst", "hier", "ihre", "ihrem", "ihren",
        "immer", "irgendwie", "jede", "jeden", "jetzt", "kann", "kannst", "kein", "keine", "keinen", "können", "könnte", "könnten",
        "machen", "macht", "mehr", "mein", "meine", "meinen", "mich", "muss", "müssen", "nach", "nicht", "nichts", "noch",
        "nochmal", "oder", "ohne", "quasi", "schon", "sehr", "sein", "seine", "seinen", "selbst", "sich", "sind", "sollen",
        "sollte", "sollten", "sondern", "sonst", "sozusagen", "über", "überhaupt", "unser", "unsere", "unter", "viel", "vielleicht",
        "waren", "wäre", "weil", "welche", "wenn", "werden", "wieder", "will", "wird", "wirklich", "wollen", "wollte", "worden",
        "wurde", "wurden", "würde", "würden", "ziemlich", "zwar", "zwischen",
        "about", "actually", "again", "also", "been", "being", "both", "could", "does", "doing", "done", "each", "from", "have",
        "having", "here", "into", "just", "kind", "know", "like", "maybe", "mean", "more", "most", "much", "only", "over",
        "please", "really", "should", "some", "something", "sort", "such", "than", "that", "their", "them", "then", "there",
        "these", "they", "this", "those", "very", "want", "well", "were", "what", "when", "where", "which", "while", "will",
        "with", "would", "your", "you're", "yeah",
    ]

    /// Digits and number words, also joined: "zweitausendsechsundzwanzig",
    /// "zwölften", "seventy".
    static func isNumber(_ word: String) -> Bool {
        if word.contains(where: \.isNumber) { return true }
        if spelledOut.contains(word) { return true }
        // Taken apart from the front. If nothing but number parts is left,
        // it is a number.
        var rest = Substring(word)
        guard rest.count >= 4 else { return false }
        var hasRoot = false
        while !rest.isEmpty {
            guard let part = parts.first(where: { rest.hasPrefix($0) }) else { return false }
            if part.count > 3 || part == "elf" { hasRoot = true }
            rest = rest.dropFirst(part.count)
        }
        return hasRoot      // "Enten" is made of endings only
    }

    private static let spelledOut: Set<String> = [
        "null", "ein", "eins", "eine", "zwei", "zwo", "drei", "vier", "fünf", "sechs", "acht", "neun", "zehn", "elf", "zwölf",
        "komma", "prozent", "halb", "viertel", "uhr", "franken", "euro", "dollar", "rappen", "cent", "plus", "strich", "minus",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "point", "percent",
        "dollars", "euros", "francs", "oclock", "half", "quarter",
        "january", "januar", "februar", "february", "märz", "march", "april", "juni", "june", "juli", "july", "august",
        "september", "oktober", "october", "november", "dezember", "december",
    ]

    private static let articles: Set<String> = ["ein", "eine", "one"]

    /// Words that may turn into digits and signs: numbers, units, and the
    /// numbers of the neighbouring languages. Only good for saying that a
    /// missing word proves nothing, because many mean something else too.
    private static func isQuantity(_ word: String) -> Bool {
        isNumber(word) || quantities.contains(word)
            || tens.contains(where: word.hasPrefix) || dutchTens.contains(where: word.hasSuffix)
    }

    private static let quantities: Set<String> = [
        "millimeter", "zentimeter", "zentimetern", "meter", "metern", "kilometer", "kilometern", "quadratmeter", "kubikmeter",
        "stundenkilometer", "stundenkilometern", "gramm", "kilo", "kilogramm", "liter", "litern", "grad", "minuten", "stunden", "sekunden",
        "centimeters", "meters", "kilometers", "feet", "foot", "inches", "pounds", "ounces", "degrees", "grams", "liters",
        // French
        "zéro", "deux", "trois", "quatre", "cinq", "sept", "huit", "neuf", "onze", "douze", "treize", "quatorze", "quinze", "seize",
        "vingt", "vingts", "cent", "cents", "mille", "heure", "heures", "virgule", "pour", "centimes", "mètres",
        "janvier", "février", "mars", "avril", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre",
        // Italian
        "zero", "due", "tre", "quattro", "cinque", "sette", "otto", "nove", "dieci", "undici", "dodici", "tredici", "quattordici",
        "quindici", "sedici", "diciassette", "diciotto", "diciannove", "cento", "mila", "virgola", "centesimi", "metri",
        "gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "dicembre",
        // Spanish and Portuguese
        "cero", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "doce", "trece", "catorce", "quince",
        "dieciséis", "diecisiete", "dieciocho", "diecinueve", "veinte", "cien", "ciento", "quinientos", "setecientos", "novecientos",
        "coma", "céntimos", "metros", "enero", "febrero", "abril", "mayo", "junio", "julio", "septiembre", "octubre",
        "noviembre", "diciembre",
        "dois", "duas", "quatro", "sete", "oito", "treze", "quatorze", "dezasseis", "dezassete", "dezoito", "dezanove", "vinte",
        "vírgula", "horas", "cêntimos", "janeiro", "fevereiro", "março", "maio", "junho", "julho", "setembro", "outubro", "dezembro",
        // Dutch
        "twee", "drie", "vijf", "zeven", "negen", "tien", "twaalf", "dertien", "veertien", "vijftien", "zestien", "zeventien",
        "achttien", "negentien", "honderd", "duizend", "procent",
        "januari", "februari", "maart", "augustus",
    ]
    private static let tens = [
        "trent", "quarant", "cinquant", "soixant", "ventun", "ventid", "ventit", "ventiq", "ventic", "ventis", "ventin", "venti",
        "sessant", "settant", "ottant", "novant", "duecento", "trecento", "quattrocento", "cinquecento", "duemila", "tremila",
        "veinti", "treint", "cuarent", "cincuent", "sesent", "setent", "ochent", "novent", "doscient", "trescient", "cuatrocient",
        "trint", "quarent", "cinquent", "sessent", "oitent", "duzent", "trezent", "quinhent",
    ]
    private static let dutchTens = ["twintig", "dertig", "veertig", "vijftig", "zestig", "zeventig", "tachtig", "negentig"]

    /// Longest first, so that "sieben" is not read as "sieb" and a rest.
    private static let parts: [String] = [
        "null", "eins", "ein", "zwei", "zwanzig", "zwan", "zwölf", "drei", "dreissig", "vier", "fünf", "sechs", "sech", "sieben",
        "sieb", "acht", "neun", "zehn", "elf", "hundert", "tausend", "million", "milliarde", "und", "zig", "ssig", "sten", "ste",
        "ten", "ter", "tes", "te", "en", "er", "es",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "eleven", "twelve", "thir", "fif", "for", "twen",
        "teen", "ty", "hundred", "thousand", "first", "second", "third", "th",
    ].sorted { $0.count > $1.count }
}
