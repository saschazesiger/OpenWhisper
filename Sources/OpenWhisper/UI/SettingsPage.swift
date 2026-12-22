import AppKit
import SwiftUI

struct SettingsPage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var history: History
    @State private var microphones: [Microphone] = []
    @State private var launchAtLogin = false
    @State private var launchError: String?
    @State private var asksToClear = false

    var body: some View {
        Page(title: AppSection.settings.title) {
            Card(title: tr("Dictation", "Diktieren")) {
                HotkeyField()
                Divider()
                Row(title: tr("Language", "Sprache"),
                    help: tr("Naming it makes short sentences more reliable. Single foreign words are still fine.",
                             "Eine feste Sprache macht kurze Sätze zuverlässiger. Einzelne Fremdwörter gehen trotzdem.")) {
                    Picker("", selection: $preferences.language) {
                        Text(tr("Detect automatically", "Automatisch erkennen")).tag(SpokenLanguage.automatic)
                        Divider()
                        ForEach(SpokenLanguage.all) { Text($0.name).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                Divider()
                Row(title: tr("Text", "Text"),
                    help: preferences.verbatim
                        ? tr("Every word exactly as spoken, fillers included.", "Jedes Wort genau wie gesprochen, auch Ähm.")
                        : tr("Without fillers and slips, with punctuation and lists.", "Ohne Füllwörter und Versprecher, mit Satzzeichen und Listen.")) {
                    Picker("", selection: $preferences.verbatim) {
                        Text(tr("Cleaned up", "Bereinigt")).tag(false)
                        Text(tr("Word for word", "Wörtlich")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Divider()
                Row(title: tr("Microphone", "Mikrofon"),
                    help: preferences.microphone.isEmpty
                        ? tr("The system's choice. Instead of Bluetooth headphones the Mac's own, because it starts faster.",
                             "Die Wahl des Systems. Statt Bluetooth-Kopfhörern das eigene des Macs, weil es schneller startet.") : nil) {
                    Picker("", selection: $preferences.microphone) {
                        Text(tr("Automatic", "Automatisch")).tag("")
                        Divider()
                        ForEach(microphones) { Text($0.name).tag($0.id) }
                        if !preferences.microphone.isEmpty, !microphones.contains(where: { $0.id == preferences.microphone }) {
                            Text(tr("Not connected", "Nicht verbunden")).tag(preferences.microphone)
                        }
                    }
                    .labelsHidden().frame(maxWidth: 210, alignment: .trailing)
                }
            }
            Card(title: tr("Result", "Ergebnis")) {
                ToggleRow(title: tr("Insert at the cursor", "Am Cursor einfügen"),
                          help: tr("Off: the text only goes to the clipboard.", "Aus: Der Text kommt nur in die Zwischenablage."),
                          isOn: $preferences.autoPaste)
                Divider()
                ToggleRow(title: tr("Bring back the clipboard", "Zwischenablage zurückholen"),
                          help: tr("What you had copied before is there again after inserting.",
                                   "Was du vorher kopiert hattest, ist nach dem Einfügen wieder da."),
                          isOn: $preferences.restoreClipboard)
                    .disabled(!preferences.autoPaste)
                Divider()
                ToggleRow(title: tr("Keep a history", "Verlauf behalten"),
                          help: tr("On this Mac only.", "Nur auf diesem Mac."), isOn: $preferences.keepHistory)
                if !history.entries.isEmpty {
                    HStack(spacing: 8) {
                        CopyButton(text: { history.asText() }, title: tr("Copy all", "Alles kopieren"))
                        Button(tr("Delete history …", "Verlauf löschen …")) { asksToClear = true }.buttonStyle(.quiet)
                    }
                }
            }
            Card(title: tr("Appearance", "Aussehen")) {
                ToggleRow(title: tr("Always show the bar", "Leiste immer zeigen"),
                          help: tr("Off: it only appears while you dictate.", "Aus: Sie erscheint nur beim Diktieren."),
                          isOn: $preferences.showIdleBar)
                Divider()
                ToggleRow(title: tr("Card with live text", "Karte mit Live-Text"), isOn: $preferences.showCard)
                Divider()
                ToggleRow(title: tr("Sounds", "Töne"), isOn: $preferences.playSounds)
                Divider()
                ToggleRow(title: tr("Open at login", "Beim Anmelden öffnen"), help: launchError,
                          isOn: Binding(get: { launchAtLogin }, set: { on in
                              launchError = LaunchAtLogin.set(on)
                              launchAtLogin = LaunchAtLogin.isEnabled
                          }))
            }
        }
        .onAppear {
            microphones = Demo.isOn ? [] : Recorder.microphones
            launchAtLogin = LaunchAtLogin.isEnabled
        }
        .onChange(of: preferences.microphone) { Recorder.shared.prepare(microphone: $0) }
        .confirmationDialog(tr("Delete all \(history.entries.count) dictations?", "Alle \(history.entries.count) Diktate löschen?"),
                            isPresented: $asksToClear) {
            Button(tr("Delete", "Löschen"), role: .destructive) { history.clear() }
        } message: {
            Text(tr("This cannot be undone.", "Das lässt sich nicht rückgängig machen."))
        }
    }
}
