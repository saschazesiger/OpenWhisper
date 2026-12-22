import AppKit
import Foundation

// Made-up data for the screenshots. `tools/shots.swift` renders the real
// views with it, so the pictures in the documentation are the actual app.
// Switched on by an environment variable; a normal launch never gets here.

enum Demo {
    static let isOn = ProcessInfo.processInfo.environment["OPENWHISPER_DEMO"] == "1"

    /// The tools have no bundle, so the icon comes from the repository.
    static var icon: NSImage? { isOn ? NSImage(contentsOfFile: "assets/AppIcon.icns") : nil }

    static let spoken = tr(
        "um could you move the meeting with Sandra from Tuesday no Wednesday to two in the afternoon and uh tell her the budget is approved",
        "ähm kannst du bitte das Meeting mit Sandra von Dienstag nein Mittwoch auf vierzehn Uhr verschieben und äh ihr sagen dass das Budget bewilligt ist")
    static let lastText = tr(
        "Could you move the meeting with Sandra to Wednesday at 2 p.m. and tell her the budget is approved?",
        "Kannst du bitte das Meeting mit Sandra auf Mittwoch, 14 Uhr verschieben und ihr sagen, dass das Budget bewilligt ist?")

    @MainActor
    static func prepare(_ preferences: Preferences) {
        preferences.server = "https://litellm.example.com"
        preferences.apiKey = "sk-demo-not-a-real-key"
        preferences.isVerified = true
        preferences.hotkey = .rightCommand
        preferences.language = SpokenLanguage.find(Interface.isGerman ? "de-DE" : "en-US")
        preferences.vocabulary = ["OpenWhisper", "LiteLLM", "Kubernetes", "Sandra Aebischer", "Q3-Budget"]
    }

    static var entries: [Entry] {
        let now = Date()
        func entry(_ minutes: Double, _ seconds: Double, _ app: String, _ text: String, _ raw: String? = nil) -> Entry {
            Entry(date: now.addingTimeInterval(-minutes * 60), duration: seconds, text: text, rawText: raw, app: app)
        }
        return [
            entry(4, 9.4, "Slack", lastText, spoken),
            entry(31, 6.1, "Mail", tr("Ship the release notes with the build, not after it. People read them once.",
                                      "Schick die Release Notes mit dem Build, nicht danach. Gelesen werden sie nur einmal.")),
            entry(85, 21.3, "Notion", tr(
                "For the move:\n1. Keep the old address alive for two months.\n2. Log every request that still uses it.\n3. Switch it off after a week without any.",
                "Für den Umzug:\n1. Die alte Adresse zwei Monate weiterlaufen lassen.\n2. Jede Anfrage protokollieren, die sie noch benutzt.\n3. Nach einer Woche ohne Anfragen abschalten.")),
            entry(1_460, 7.8, "Notes", tr("Note to self: the invoice for the studio is due on the fourteenth.",
                                           "Notiz an mich: Die Rechnung für das Atelier ist am Vierzehnten fällig.")),
            entry(1_530, 14.2, "Xcode", tr("The error only shows up when a second dictation starts before the first one has arrived.",
                                            "Der Fehler tritt nur auf, wenn ein zweites Diktat beginnt, bevor das erste angekommen ist.")),
        ]
    }
}
