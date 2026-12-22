import Foundation

// Two languages, side by side in the code. With so few sentences a string
// table would only put distance between a button and its words.

enum Interface {
    static let isGerman: Bool = {
        if let forced = ProcessInfo.processInfo.environment["OPENWHISPER_LANG"] { return forced == "de" }
        return Locale.preferredLanguages.first?.lowercased().hasPrefix("de") ?? false
    }()
}

func tr(_ english: String, _ german: String) -> String { Interface.isGerman ? german : english }
