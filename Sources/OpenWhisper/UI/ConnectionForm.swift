import AppKit
import SwiftUI

// The way to Gemini: one key from Google, or a LiteLLM server of one's own.
// The same form in the setup and in the settings.

/// One screen with one thing to do: a title, a sentence, the thing itself,
/// and the buttons at the bottom.
struct Step<Content: View, Buttons: View>: View {
    var title: String
    var text: String?
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 26, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if let text {
                        Text(text).font(.system(size: 14)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    }
                    content.padding(.top, text == nil ? 14 : 28)
                }
                .frame(width: 440, alignment: .leading)
                .padding(.top, 52)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
            HStack(spacing: 18) { buttons }
                .padding(.horizontal, 24)
                .padding(.bottom, 22)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The form in the settings: the same step, with a way back.
struct ConnectPage: View {
    @EnvironmentObject var navigation: Navigation
    @EnvironmentObject var connection: ConnectionModel

    var body: some View {
        ConnectStep {
            Button(tr("Back", "Zurück")) { navigation.isConnecting = false }.buttonStyle(.quiet)
            Spacer()
            Button(tr("Done", "Fertig")) { navigation.isConnecting = false }
                .buttonStyle(.main)
                .keyboardShortcut(.defaultAction)
                .disabled(!connection.isConnected)
        }
    }
}

struct ConnectStep<Buttons: View>: View {
    @EnvironmentObject var connection: ConnectionModel
    @ViewBuilder var buttons: Buttons

    var body: some View {
        Step(title: title, text: text) {
            VStack(alignment: .leading, spacing: 18) {
                if connection.usesServer { ServerFields() } else { GoogleFields() }
                CheckResult()
                Button(connection.usesServer ? tr("Use a Google key instead", "Stattdessen einen Google-Schlüssel verwenden")
                                             : tr("Use my own LiteLLM server", "Eigenen LiteLLM-Server verwenden")) {
                    connection.use(server: !connection.usesServer)
                }
                .buttonStyle(.quiet)
            }
        } buttons: {
            buttons
        }
        .animation(Motion.fade, value: connection.state)
        .animation(Motion.fade, value: connection.usesServer)
    }

    private var title: String {
        connection.usesServer ? tr("Connect your server", "Server verbinden") : tr("Connect to Google", "Mit Google verbinden")
    }

    private var text: String {
        connection.usesServer
            ? tr("OpenWhisper reaches Gemini through your LiteLLM server. The Google key stays there.",
                 "OpenWhisper erreicht Gemini über deinen LiteLLM-Server. Der Google-Schlüssel bleibt dort.")
            : tr("OpenWhisper writes with Google's Gemini. You need a free key for it.",
                 "OpenWhisper schreibt mit Gemini von Google. Dafür brauchst du einen kostenlosen Schlüssel.")
    }
}

// ---------------------------------------------------------------- Fields

private struct GoogleFields: View {
    @EnvironmentObject var connection: ConnectionModel
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(tr("Get a key", "Schlüssel holen")) {
                NSWorkspace.shared.open(Web.geminiKey)
                // Back from the browser the cursor is where the key belongs.
                isTyping = true
            }
            .controlSize(.large)
            SecureField(tr("Paste the key here", "Schlüssel hier einfügen"),
                        text: Binding(get: { connection.googleKey }, set: { connection.edit(googleKey: $0) }))
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused($isTyping)
                .onSubmit { connection.check() }
            Text(tr("The key stays in this Mac's keychain. On the free tier Google may use dictations to improve its products.",
                    "Der Schlüssel bleibt im Schlüsselbund dieses Macs. Im Gratiskontingent darf Google Diktate zur Verbesserung seiner Produkte nutzen."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ServerFields: View {
    @EnvironmentObject var connection: ConnectionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            field(tr("Address", "Adresse")) {
                TextField("https://litellm.example.com",
                          text: Binding(get: { connection.server }, set: { connection.edit(server: $0) }))
                    .accessibilityLabel(tr("Address", "Adresse"))
            }
            if isReadable {
                Text(tr("Without https anyone on the way can read your key and hear your dictation.",
                        "Ohne https kann unterwegs jeder deinen Schlüssel lesen und dein Diktat mithören."))
                    .font(.system(size: 12)).foregroundStyle(Theme.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }
            field(tr("LiteLLM key", "LiteLLM-Schlüssel")) {
                SecureField("sk-…", text: Binding(get: { connection.apiKey }, set: { connection.edit(apiKey: $0) }))
                    .accessibilityLabel(tr("LiteLLM key", "LiteLLM-Schlüssel"))
            }
            HStack(spacing: 14) {
                Button(tr("Check", "Prüfen")) { connection.check() }
                    .controlSize(.large)
                    .disabled(!connection.canCheck)
                Button(tr("How to set it up", "So richtest du ihn ein")) { NSWorkspace.shared.open(Web.server) }
                    .buttonStyle(.quiet)
            }
        }
    }

    private var isReadable: Bool {
        guard let address = ServerAddress(connection.server) else { return false }
        return !address.isEncrypted && !address.isLocal
    }

    private func field<Input: View>(_ name: String, @ViewBuilder input: () -> Input) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: 13)).accessibilityHidden(true)
            input()
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .onSubmit { connection.check() }
        }
    }
}

/// What came of it, right under the field.
private struct CheckResult: View {
    @EnvironmentObject var connection: ConnectionModel

    var body: some View {
        switch connection.state {
        case .untested:
            // A pasted key is checked by itself, a stored one is not. The
            // server's form has this button next to its fields.
            if !connection.usesServer, connection.canCheck {
                Button(tr("Check", "Prüfen")) { connection.check() }.controlSize(.large)
            }
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(tr("Checking …", "Wird geprüft …")).foregroundStyle(.secondary)
            }
        case .success:
            HStack(spacing: 7) {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.good)
                Text(tr("Connected", "Verbunden"))
            }
            .accessibilityElement(children: .combine)
        case .failure(let problem):
            failure(ProblemText(problem, usesServer: connection.usesServer), problem)
        }
    }

    private func failure(_ text: ProblemText, _ problem: ConnectionProblem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text.title).fontWeight(.semibold).foregroundStyle(Theme.bad)
            Text(text.detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            HStack(spacing: 14) {
                if !connection.usesServer {
                    Button(tr("Try again", "Nochmal versuchen")) { connection.check() }.buttonStyle(.quiet)
                }
                // Since macOS 15 the home network is a permission of its own.
                if case .noAnswer = problem, connection.usesServer, ServerAddress(connection.server)?.isLocal == true {
                    Button(tr("Open Local Network settings", "Einstellungen für lokales Netzwerk öffnen")) { Permissions.openLocalNetworkSettings() }
                        .buttonStyle(.quiet)
                }
            }
            .padding(.top, 2)
        }
    }
}
