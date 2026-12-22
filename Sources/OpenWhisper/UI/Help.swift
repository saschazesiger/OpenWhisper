import AppKit
import SwiftUI

struct HelpPage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var navigation: Navigation

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        Page(title: AppSection.help.title) {
            Card(title: tr("How to dictate", "So diktierst du"), spacing: 13) {
                gesture([preferences.hotkey.label], tr("hold", "halten"), tr("Speak. Let go, and the text is inserted.", "Sprechen. Loslassen, und der Text wird eingefügt."))
                gesture([preferences.hotkey.label, preferences.hotkey.label], tr("tap twice", "zweimal tippen"),
                        tr("Hands-free. Tap once more to finish.", "Freie Hände. Nochmal tippen beendet."))
                gesture(["esc"], tr("while speaking", "beim Sprechen"), tr("Discards the dictation.", "Verwirft das Diktat."))
            }
            Card(title: tr("If something does not work", "Wenn etwas nicht geht"), spacing: 0) {
                question(tr("Nothing happens when I press the key", "Beim Drücken der Taste passiert nichts"),
                         tr("The Accessibility permission is usually the reason. Switch it on again after an update. If it is on and still does not count, remove OpenWhisper from the list and add it again.",
                            "Meist liegt es an der Berechtigung für Bedienungshilfen. Schalte sie nach einem Update neu ein. Ist sie an und gilt trotzdem nicht, entferne OpenWhisper aus der Liste und füge es neu hinzu."),
                         tr("Open settings", "Einstellungen öffnen")) { Permissions.openAccessibilitySettings() }
                Divider()
                question(tr("The text appears, but is not inserted", "Der Text erscheint, wird aber nicht eingefügt"),
                         tr("Then macOS does not let the app press keys. The text is on the clipboard: Command-V inserts it. The same permission as above solves it.",
                            "Dann darf die App keine Tasten drücken. Der Text liegt in der Zwischenablage, mit Befehl-V kommt er. Dieselbe Berechtigung wie oben löst es."), nil) {}
                Divider()
                question(tr("“The server cannot be reached”", "«Der Server ist nicht erreichbar»"),
                         tr("The check shows where the way ends. Your recording is kept and waits on the home page.",
                            "Die Prüfung zeigt, wo der Weg endet. Deine Aufnahme bleibt erhalten und wartet auf der Übersicht."),
                         tr("Check connection", "Verbindung prüfen")) { navigation.section = .connection }
                Divider()
                question(tr("Gemini followed my sentence instead of writing it", "Gemini hat meinen Satz befolgt statt geschrieben"),
                         tr("In the cleaned-up mode Gemini understands commands like “delete that”. OpenWhisper notices most of these cases and fetches the exact wording. If you dictate a lot of instructions, choose “Word for word” in the settings.",
                            "Im bereinigten Modus versteht Gemini Befehle wie «lösch das». OpenWhisper bemerkt die meisten dieser Fälle und holt den Wortlaut. Diktierst du oft Anweisungen, wähle in den Einstellungen «Wörtlich»."),
                         tr("Open settings", "Einstellungen öffnen")) { navigation.section = .settings }
                Divider()
                question(tr("Where does my voice go?", "Wohin geht meine Stimme?"),
                         tr("From this Mac to your LiteLLM server and on to Google. Nothing is stored there by OpenWhisper. On this Mac only the text stays, and a recording only if it could not be sent. On Google's free tier Google may use the data to improve its products, on the paid tier not.",
                            "Von diesem Mac zu deinem LiteLLM-Server und weiter zu Google. OpenWhisper speichert dort nichts. Auf diesem Mac bleibt nur der Text, und eine Aufnahme nur, wenn sie nicht gesendet werden konnte. Im Gratiskontingent darf Google die Daten zur Verbesserung seiner Produkte nutzen, im bezahlten nicht."), nil) {}
            }
            Card(title: tr("For a bug report", "Für einen Fehlerbericht")) {
                Text(tr("Contains versions, permissions and timings. No text, no key, no address.",
                        "Enthält Versionen, Berechtigungen und Zeiten. Keinen Text, keinen Schlüssel, keine Adresse."))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    CopyButton(text: { Log.snapshot() }, title: tr("Copy diagnostics", "Diagnose kopieren"))
                    Button(tr("Show log", "Log zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }.buttonStyle(.quiet)
                    Button("GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/saschazesiger/OpenWhisper")!) }.buttonStyle(.quiet)
                    Button(tr("Run setup again", "Einrichtung wiederholen")) { MainWindow.shared.startSetup() }.buttonStyle(.quiet)
                }
            }
            Text("OpenWhisper \(version)").font(.system(size: 11.5)).foregroundStyle(.tertiary).padding(.leading, 4)
        }
    }

    private func gesture(_ keys: [String], _ how: String, _ what: String) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) { ForEach(Array(keys.enumerated()), id: \.offset) { KeyCap(text: $0.element) } }
                .frame(width: 168, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(how).font(.system(size: 13, weight: .semibold))
                Text(what).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        }
    }

    private func question(_ title: String, _ answer: String, _ button: String?, action: @escaping () -> Void) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 9) {
                Text(answer).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let button { Button(button, action: action).buttonStyle(.quiet) }
            }
            .padding(.top, 7).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title).font(.system(size: 13.5, weight: .medium)).padding(.vertical, 9)
        }
    }
}
