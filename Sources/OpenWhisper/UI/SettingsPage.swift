import AppKit
import SwiftUI

struct SettingsPage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var history: History
    @State private var microphones: [Microphone] = []
    @State private var startsAtLogin = false
    @State private var loginProblem: String?
    @State private var asksToClear = false

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HotkeyMenu()
                } label: {
                    RowLabel(title: tr("Key", "Taste"),
                             help: tr("Hold it to speak. Tap it twice for hands-free. Escape discards.",
                                      "Zum Sprechen halten. Zweimal tippen für freie Hände. Escape verwirft."))
                }
                if preferences.hotkey.usesFn { FnWarning() }
                Picker(tr("Language", "Sprache"), selection: $preferences.language) {
                    Text(tr("Automatic", "Automatisch")).tag(SpokenLanguage.automatic)
                    Divider()
                    ForEach(SpokenLanguage.all) { Text($0.name).tag($0) }
                }
                microphone
                Toggle(isOn: removesFillers) {
                    RowLabel(title: tr("Remove filler words", "Füllwörter entfernen"),
                             help: tr("Off: every word exactly as spoken.", "Aus: jedes Wort genau wie gesprochen."))
                }
                WordsField()
            }
            Section {
                LabeledContent {
                    Button(tr("Change", "Ändern")) { MainWindow.shared.connect() }
                        .accessibilityLabel(tr("Change connection", "Verbindung ändern"))
                } label: {
                    RowLabel(title: connectionName, help: connectionStatus)
                }
            }
            Section {
                Toggle(isOn: $preferences.autoPaste) {
                    RowLabel(title: tr("Insert at the cursor", "Am Cursor einfügen"),
                             help: tr("Off: the text only goes to the clipboard.", "Aus: Der Text kommt nur in die Zwischenablage."))
                }
                Toggle(tr("Live text", "Live-Text"), isOn: $preferences.showCard)
                Toggle(tr("Always show the bar", "Leiste immer zeigen"), isOn: $preferences.showIdleBar)
                Toggle(tr("Sounds", "Töne"), isOn: $preferences.playSounds)
                Toggle(isOn: loginItem) {
                    RowLabel(title: tr("Start at login", "Beim Anmelden starten"), help: loginProblem)
                }
                Toggle(tr("Keep history", "Verlauf behalten"), isOn: $preferences.keepHistory)
                if saved > 0 {
                    Button(tr("Delete history …", "Verlauf löschen …")) { asksToClear = true }
                }
            } footer: {
                footer
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .scrollContentBackground(.hidden)
        .onAppear {
            microphones = Demo.isOn ? [] : Recorder.microphones
            startsAtLogin = LaunchAtLogin.isEnabled
        }
        .onChange(of: preferences.microphone) { Recorder.shared.prepare(microphone: $0) }
        .confirmationDialog(clearQuestion, isPresented: $asksToClear) {
            Button(tr("Delete", "Löschen"), role: .destructive) { history.clear() }
        } message: {
            Text(tr("This cannot be undone.", "Das lässt sich nicht rückgängig machen."))
        }
    }

    // ------------------------------------------------------------ rows

    private var microphone: some View {
        Picker(tr("Microphone", "Mikrofon"), selection: $preferences.microphone) {
            Text(tr("Automatic", "Automatisch")).tag("")
            Divider()
            ForEach(microphones) { Text($0.name).tag($0.id) }
            if !preferences.microphone.isEmpty, !microphones.contains(where: { $0.id == preferences.microphone }) {
                Text(tr("Not connected", "Nicht verbunden")).tag(preferences.microphone)
            }
        }
    }

    /// What "Delete history" deletes: texts, and recordings that never became one.
    private var saved: Int { history.entries.count + history.unsent.count }

    private var clearQuestion: String {
        saved == 1 ? tr("Delete the dictation?", "Das Diktat löschen?") : tr("Delete all \(saved) dictations?", "Alle \(saved) Diktate löschen?")
    }

    private var removesFillers: Binding<Bool> {
        Binding(get: { !preferences.verbatim }, set: { preferences.verbatim = !$0 })
    }

    private var loginItem: Binding<Bool> {
        Binding(get: { startsAtLogin }, set: { isOn in
            loginProblem = LaunchAtLogin.set(isOn)
            startsAtLogin = LaunchAtLogin.isEnabled
        })
    }

    private var connectionName: String {
        guard preferences.usesServer else { return "Google Gemini" }
        guard let host = ServerAddress(preferences.server)?.host else { return "LiteLLM" }
        return "LiteLLM, " + host
    }

    private var connectionStatus: String {
        if !preferences.hasConnection { return tr("Not connected", "Nicht verbunden") }
        return preferences.isVerified ? tr("Connected", "Verbunden") : tr("Not checked", "Nicht geprüft")
    }

    // ------------------------------------------------------------ footer

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    private var footer: some View {
        HStack(spacing: 16) {
            Text("OpenWhisper " + version).foregroundStyle(.secondary)
            Button(tr("Help", "Hilfe")) { NSWorkspace.shared.open(Web.help) }.buttonStyle(.quiet)
            CopyDiagnostics()
            Spacer()
        }
        .font(.system(size: 11))
        .padding(.top, 10)
    }
}

private struct CopyDiagnostics: View {
    @State private var isDone = false

    var body: some View {
        Button(isDone ? tr("Copied", "Kopiert") : tr("Copy diagnostics", "Diagnose kopieren")) {
            Inserter.copy(Log.snapshot())
            isDone = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { isDone = false }
        }
        .buttonStyle(.quiet)
        .help(tr("Versions, permissions and timings. No text, no key, no address.",
                 "Versionen, Berechtigungen und Zeiten. Kein Text, kein Schlüssel, keine Adresse."))
    }
}

/// Names and terms Gemini should know. A hint for listening, not a
/// replacement list.
private struct WordsField: View {
    @EnvironmentObject var preferences: Preferences
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RowLabel(title: tr("Your words", "Eigene Wörter"), help: help)
            TextField("", text: $text, prompt: Text(tr("Sandra Aebischer, Kubernetes", "Sandra Aebischer, Kubernetes")), axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...5)
                .accessibilityLabel(tr("Your words", "Eigene Wörter"))
        }
        .onAppear { text = Vocabulary.text(preferences.vocabulary) }
        .onChange(of: text) { typed in
            let words = Vocabulary.parse(typed)
            if words != preferences.vocabulary { preferences.vocabulary = words }
        }
    }

    private var help: String {
        if preferences.vocabulary.count > 40 {
            return tr("A short list works better: with many words Gemini hears some that were not said.",
                      "Eine kurze Liste wirkt besser: Bei vielen Wörtern hört Gemini auch solche, die niemand gesagt hat.")
        }
        return tr("Names and terms that should be spelled right, separated by commas.",
                  "Namen und Begriffe, die richtig geschrieben werden sollen, mit Komma getrennt.")
    }
}
