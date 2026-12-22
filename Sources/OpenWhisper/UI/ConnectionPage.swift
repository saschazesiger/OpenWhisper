import AppKit
import SwiftUI

// The way to Gemini: this Mac, the LiteLLM server, Google. The form, a check
// that walks along the way, and exactly what has to be in place.

struct ConnectionPage: View {
    var body: some View {
        Page(title: AppSection.connection.title,
             subtitle: tr("Your voice goes to your own LiteLLM server and from there to Gemini. The Google key never leaves the server.",
                          "Deine Stimme geht an deinen eigenen LiteLLM-Server und von dort zu Gemini. Der Google-Schlüssel bleibt auf dem Server.")) {
            ConnectionForm()
            Prerequisites()
        }
    }
}

// ---------------------------------------------------------------- Form

struct ConnectionForm: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var connection: ConnectionModel
    @State private var showsKey = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 5) {
                label(tr("Address of the LiteLLM server", "Adresse des LiteLLM-Servers"))
                TextField("https://litellm.example.com", text: Binding(
                    get: { preferences.server }, set: { if $0 != preferences.server { preferences.server = $0; connection.edited() } }))
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .onSubmit(check)
                if let address = ServerAddress(preferences.server), !address.isEncrypted, !address.isLocal {
                    Label(tr("Without https anyone on the way can read your key and hear your dictation.",
                             "Ohne https kann unterwegs jeder deinen Schlüssel lesen und dein Diktat mithören."),
                          systemImage: "lock.open.fill")
                        .font(.system(size: 12)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                label(tr("LiteLLM key", "LiteLLM-Schlüssel"))
                HStack(spacing: 8) {
                    let key = Binding(get: { preferences.apiKey },
                                      set: { if $0 != preferences.apiKey { preferences.apiKey = $0; connection.edited() } })
                    Group {
                        if showsKey { TextField("sk-…", text: key) } else { SecureField("sk-…", text: key) }
                    }
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .onSubmit(check)
                    Button { showsKey.toggle() } label: { Image(systemName: showsKey ? "eye.slash" : "eye").frame(width: 22) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel(tr("Show key", "Schlüssel zeigen"))
                }
                Text(tr("Not the Google key. It is stored in the keychain of this Mac.",
                        "Nicht der Google-Schlüssel. Er liegt im Schlüsselbund dieses Macs."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Route(state: connection.state, reached: connection.reached)
            HStack(spacing: 12) {
                Button(action: check) {
                    HStack(spacing: 7) {
                        if connection.state == .running { ProgressView().controlSize(.small).tint(.white) }
                        Text(connection.state == .running ? tr("Checking …", "Prüft …") : tr("Check connection", "Verbindung prüfen"))
                    }
                }
                .buttonStyle(.main)
                .disabled(!preferences.hasConnection || connection.state == .running)
                if case .success(let time) = connection.state {
                    Text(tr("Everything works. Ready in \(time) ms.", "Alles funktioniert. Bereit in \(time) ms."))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                        .transition(.blurIn(scale: 0.9))
                }
            }
            if case .failure(let problem) = connection.state {
                ProblemView(problem: problem).transition(.blurIn(scale: 0.97))
            }
        }
    }

    private func check() {
        guard preferences.hasConnection, connection.state != .running else {
            if ServerAddress(preferences.server) == nil, !preferences.server.isEmpty { connection.state = .failure(.badAddress) }
            return
        }
        Task { await connection.check() }
    }

    private func label(_ text: String) -> some View { Text(text).font(.system(size: 12.5, weight: .semibold)) }
}

/// Five stations on a line. The line fills as far as the check has come.
private struct Route: View {
    var state: ConnectionModel.State
    var reached: Set<ConnectionStep>

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(ConnectionStep.allCases, id: \.self) { step in
                VStack(spacing: 7) {
                    ZStack {
                        HStack(spacing: 0) {
                            line(isOn: isReached(step), isVisible: step != .server)
                            line(isOn: next(step).map(isReached) ?? false, isVisible: step != .live)
                        }
                        station(step)
                    }
                    .frame(height: 24)
                    Text(name(step)).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isReached(step) || isFailed(step) ? .primary : .secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(name(step) + ": " + (isReached(step) ? tr("fine", "in Ordnung")
                    : isFailed(step) ? tr("failed", "fehlgeschlagen") : tr("not checked", "nicht geprüft")))
            }
        }
        .padding(.vertical, 4)
    }

    private func line(isOn: Bool, isVisible: Bool) -> some View {
        Rectangle().fill(isOn ? AnyShapeStyle(Theme.mint) : AnyShapeStyle(Color.primary.opacity(0.12)))
            .frame(height: 2).opacity(isVisible ? 1 : 0)
    }

    private func station(_ step: ConnectionStep) -> some View {
        ZStack {
            Circle().fill(Tone.card)
            if isReached(step) {
                Circle().fill(Theme.mint)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .transition(.blurIn(scale: 0.2))
            } else if isFailed(step) {
                Circle().fill(Theme.coral)
                Image(systemName: "exclamationmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .transition(.blurIn(scale: 0.2))
            } else if isRunning(step) {
                Circle().strokeBorder(Theme.violet.opacity(0.3), lineWidth: 2)
                ProgressView().controlSize(.mini)
            } else {
                Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 2)
            }
        }
        .frame(width: 22, height: 22)
    }

    private func isReached(_ step: ConnectionStep) -> Bool { reached.contains(step) }
    private func next(_ step: ConnectionStep) -> ConnectionStep? { ConnectionStep(rawValue: step.rawValue + 1) }
    private func isFailed(_ step: ConnectionStep) -> Bool {
        if case .failure(let problem) = state { return problem.step == step }
        return false
    }
    private func isRunning(_ step: ConnectionStep) -> Bool {
        state == .running && ConnectionStep.allCases.first { !reached.contains($0) } == step
    }

    private func name(_ step: ConnectionStep) -> String {
        switch step {
        case .server: return tr("Server", "Server")
        case .key: return tr("Key", "Schlüssel")
        case .relay: return tr("Extension", "Erweiterung")
        case .gemini: return "Gemini"
        case .live: return tr("Live", "Live")
        }
    }
}

private struct ProblemView: View {
    var problem: ConnectionProblem

    var body: some View {
        let text = Self.text(problem)
        VStack(alignment: .leading, spacing: 9) {
            Text(text.title).font(.system(size: 13.5, weight: .semibold))
            Text(text.detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let code = text.code { CodeBlock(text: code) }
            if case .noAnswer = problem, ServerAddress(Preferences.shared.server)?.isLocal == true {
                Button(tr("Open Local Network settings", "Einstellungen für lokales Netzwerk")) { Permissions.openLocalNetworkSettings() }
                    .buttonStyle(.quiet)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.coral.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.coral.opacity(0.35), lineWidth: 1))
    }

    static func text(_ problem: ConnectionProblem) -> (title: String, detail: String, code: String?) {
        switch problem {
        case .badAddress:
            return (tr("This is not an address", "Das ist keine Adresse"),
                    tr("It should look like https://litellm.example.com or http://192.168.1.20:4000.",
                       "Sie sollte aussehen wie https://litellm.example.com oder http://192.168.1.20:4000."), nil)
        case .hostNotFound:
            return (tr("No server with this name", "Kein Server mit diesem Namen"),
                    tr("Check the spelling. Does the server need a VPN?", "Prüfe die Schreibweise. Braucht der Server ein VPN?"), nil)
        case .certificate:
            return (tr("The certificate is not trusted", "Dem Zertifikat wird nicht vertraut"),
                    tr("It is expired, made for another name, or self-signed. Install a valid one on the server, for example with Let's Encrypt.",
                       "Es ist abgelaufen, für einen anderen Namen ausgestellt oder selbst signiert. Installiere auf dem Server ein gültiges, zum Beispiel mit Let's Encrypt."), nil)
        case .notEncrypted:
            return (tr("This port does not speak https", "Dieser Port spricht kein https"),
                    tr("LiteLLM itself only speaks http. In your own network start the address with http://. For access from outside, put a reverse proxy with a certificate in front.",
                       "LiteLLM selbst spricht nur http. Schreib die Adresse im eigenen Netz mit http:// am Anfang. Für Zugriff von aussen gehört ein Reverse Proxy mit Zertifikat davor."), nil)
        case .redirected(let target):
            return (tr("The server points to another address", "Der Server verweist auf eine andere Adresse"),
                    tr("Enter the address where LiteLLM itself answers. If a login page stands in front of it, it has to let this app through. The server points to:",
                       "Trag die Adresse ein, unter der LiteLLM selbst antwortet. Steht eine Anmeldeseite davor, muss sie diese App durchlassen. Der Server verweist auf:") + "\n" + target, nil)
        case .geminiQuota:
            return (tr("Google's quota is used up", "Das Kontingent bei Google ist aufgebraucht"),
                    tr("Everything is set up correctly. The free tier has limits per minute and per day. Try again later, or switch on billing in Google AI Studio.",
                       "Es ist alles richtig eingerichtet. Das Gratiskontingent gilt pro Minute und pro Tag. Versuch es später nochmal oder aktiviere in Google AI Studio die Abrechnung."), nil)
        case .noAnswer(let detail):
            return (tr("The server does not answer", "Der Server antwortet nicht"),
                    tr("Is LiteLLM running, and is the port right (usually 4000)? In a home network macOS must also allow the app to reach local devices.",
                       "Läuft LiteLLM, und stimmt der Port (meist 4000)? Im Heimnetz muss macOS der App zudem den Zugriff auf lokale Geräte erlauben.")
                    + "\n" + detail, nil)
        case .notLiteLLM(let status):
            return (tr("Something else answers there", "Dort antwortet etwas anderes"),
                    tr("A server is running at this address, but it is not LiteLLM (status \(status)). Is a sub-path or a port missing?",
                       "Unter dieser Adresse läuft ein Server, aber nicht LiteLLM (Status \(status)). Fehlt ein Unterpfad oder ein Port?"), nil)
        case .serverError(let status):
            return (tr("The server reports error \(status)", "Der Server meldet Fehler \(status)"),
                    tr("LiteLLM is probably still starting or not running. Look at its log.",
                       "Wahrscheinlich startet LiteLLM noch oder läuft nicht. Ein Blick in sein Log hilft."), nil)
        case .keyRefused(let detail):
            return (tr("LiteLLM refuses the key", "LiteLLM lehnt den Schlüssel ab"),
                    tr("Is it complete, still valid, and allowed for the model \(GeminiLive.model)? The Google key does not belong here.",
                       "Ist er vollständig, noch gültig und für das Modell \(GeminiLive.model) erlaubt? Der Google-Schlüssel gehört nicht hierher.")
                    + (detail.isEmpty ? "" : "\n" + tr("LiteLLM says: ", "LiteLLM sagt: ") + detail), nil)
        case .relayMissing:
            return (tr("The extension is missing", "Die Erweiterung fehlt"),
                    tr("LiteLLM runs and accepts the key, but does not know openwhisper_live.py. Do step 3 below, then restart LiteLLM.",
                       "LiteLLM läuft und akzeptiert den Schlüssel, kennt aber openwhisper_live.py nicht. Mach unten Schritt 3 und starte LiteLLM danach neu."), nil)
        case .relayOutdated:
            return (tr("The extension is too old", "Die Erweiterung ist zu alt"),
                    tr("Replace openwhisper_live.py on the server with the one from step 3, then restart LiteLLM.",
                       "Ersetze openwhisper_live.py auf dem Server durch die aus Schritt 3 und starte LiteLLM neu."), nil)
        case .geminiKeyMissing:
            return (tr("The server has no Gemini key", "Dem Server fehlt der Gemini-Schlüssel"),
                    tr("Set this variable where LiteLLM runs, then restart it:", "Setze diese Variable dort, wo LiteLLM läuft, und starte es neu:"),
                    "GEMINI_API_KEY=…")
        case .geminiKeyRefused(let detail):
            return (tr("Google refuses the Gemini key", "Google lehnt den Gemini-Schlüssel ab"),
                    tr("Check GEMINI_API_KEY on the server. Google says:", "Prüfe GEMINI_API_KEY auf dem Server. Google sagt:") + "\n" + detail, nil)
        case .geminiUnreachable(let detail):
            return (tr("The server does not reach Google", "Der Server erreicht Google nicht"),
                    tr("It needs outgoing access to generativelanguage.googleapis.com, port 443.",
                       "Er braucht ausgehenden Zugriff auf generativelanguage.googleapis.com, Port 443.") + "\n" + detail, nil)
        case .noWebSocket(let status):
            return (tr("WebSockets do not get through", "WebSockets kommen nicht durch"),
                    tr("Normal requests work, the live connection does not", "Normale Anfragen gehen, die Live-Verbindung nicht")
                    + (status.map { " (\($0))" } ?? "") + ". "
                    + tr("The reverse proxy in front of LiteLLM has to pass them on. For nginx:",
                         "Der Reverse Proxy vor LiteLLM muss sie durchlassen. Für nginx:"), Snippets.nginx)
        case .liveFailed(let detail):
            return (tr("The live connection broke off", "Die Live-Verbindung brach ab"), detail, nil)
        }
    }
}

// ---------------------------------------------------------------- Prerequisites

enum Snippets {
    static let config = """
    litellm_settings:
      callbacks: ["openwhisper_live.handler"]
    """
    static let volume = """
    volumes:
      - ./openwhisper_live.py:/app/openwhisper_live.py:ro
    """
    static let compose = "docker compose up -d"
    static let nginx = """
    location / {
        proxy_pass http://127.0.0.1:4000;
        proxy_set_header Host $host;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
    }
    """
    static let key = """
    curl https://litellm.example.com/key/generate \\
      -H "Authorization: Bearer $LITELLM_MASTER_KEY" \\
      -H "Content-Type: application/json" \\
      -d '{"key_alias": "openwhisper", "models": ["\(GeminiLive.model)"],
           "allowed_routes": ["\(ConnectionCheck.healthPath)", "\(ConnectionCheck.livePath)"]}'
    """
}

struct Prerequisites: View {
    @EnvironmentObject var connection: ConnectionModel
    @State private var hasServer = true
    @State private var geminiKey = ""

    var body: some View {
        Card(title: tr("What you need", "Was du brauchst"), spacing: 20) {
            Picker("", selection: $hasServer.animation(Motion.soft)) {
                Text(tr("I already run LiteLLM", "Ich habe schon LiteLLM")).tag(true)
                Text(tr("I start from scratch", "Ich fange bei null an")).tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if hasServer { existing.transition(.opacity) } else { fresh.transition(.opacity) }
            if let error = connection.saveError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5)).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var existing: some View {
        step(1, tr("A Gemini key", "Ein Gemini-Schlüssel"),
             tr("Free from Google AI Studio. The free tier has limits; paid, an hour of dictation costs about 0.40 dollars.",
                "Gratis bei Google AI Studio. Das Gratiskontingent ist begrenzt; bezahlt kostet eine Stunde Diktat rund 0.40 Dollar.")) {
            googleButton
            hint(tr("It belongs on the server, as an environment variable:", "Er gehört auf den Server, als Umgebungsvariable:"))
            CodeBlock(text: "GEMINI_API_KEY=…")
        }
        step(2, tr("LiteLLM Proxy, reachable from this Mac", "LiteLLM Proxy, erreichbar von diesem Mac"),
             tr("Version \(Self.minimumVersion) or newer. A reverse proxy in front of it must pass WebSockets on. Caddy and Traefik do so by themselves, nginx needs this:",
                "Version \(Self.minimumVersion) oder neuer. Ein Reverse Proxy davor muss WebSockets durchlassen. Caddy und Traefik tun das von selbst, nginx braucht das hier:")) {
            CodeBlock(text: Snippets.nginx)
        }
        step(3, tr("The small extension", "Die kleine Erweiterung"),
             tr("One file. Without it LiteLLM drops the live text and the clean-up. Put it next to config.yaml and add these lines:",
                "Eine Datei. Ohne sie lässt LiteLLM den Live-Text und die Bereinigung weg. Leg sie neben config.yaml und ergänze diese Zeilen:")) {
            HStack(spacing: 8) {
                Button(tr("Save openwhisper_live.py …", "openwhisper_live.py sichern …")) { connection.saveExtension() }.buttonStyle(.main)
                savedButton(connection.extensionFolder)
            }
            CodeBlock(text: Snippets.config)
            hint(tr("In Docker the file has to be mounted as well. Then restart LiteLLM.",
                    "In Docker muss die Datei zusätzlich eingebunden werden. Danach LiteLLM neu starten."))
            CodeBlock(text: Snippets.volume)
        }
        step(4, tr("A LiteLLM key for this app", "Ein LiteLLM-Schlüssel für diese App"),
             tr("A key of its own that can dictate and nothing else. LiteLLM needs its database for this (DATABASE_URL).",
                "Ein eigener Schlüssel, der nur diktieren darf. LiteLLM braucht dafür seine Datenbank (DATABASE_URL).")) {
            CodeBlock(text: Snippets.key)
            hint(tr("LiteLLM does not count this traffic, so budgets there do not limit it. Set a spending limit in Google AI Studio.",
                    "LiteLLM zählt diesen Verkehr nicht mit, Budgets dort begrenzen ihn also nicht. Setz ein Ausgabenlimit in Google AI Studio."))
            hint(tr("Enter it above together with the address, then check the connection.",
                    "Trag ihn oben mit der Adresse ein und prüf die Verbindung."))
        }
    }

    @ViewBuilder
    private var fresh: some View {
        step(1, "Docker", tr("On this Mac or on a small server that is always on. Docker Desktop or OrbStack are fine.",
                             "Auf diesem Mac oder einem kleinen Server, der immer läuft. Docker Desktop oder OrbStack genügen.")) {}
        step(2, tr("A Gemini key", "Ein Gemini-Schlüssel"),
             tr("Free from Google AI Studio. Paste it here; it goes only into the server's folder, not into this app.",
                "Gratis bei Google AI Studio. Füg ihn hier ein; er kommt nur in den Ordner des Servers, nicht in diese App.")) {
            HStack(spacing: 8) {
                SecureField("AIza…", text: $geminiKey).textFieldStyle(.roundedBorder).controlSize(.large)
                googleButton
            }
        }
        step(3, tr("The server folder", "Der Server-Ordner"),
             tr("OpenWhisper writes everything for you: LiteLLM, database, extension and random passwords. Address and key above are filled in as well.",
                "OpenWhisper schreibt alles für dich: LiteLLM, Datenbank, Erweiterung und zufällige Passwörter. Adresse und Schlüssel oben sind danach auch ausgefüllt.")) {
            HStack(spacing: 8) {
                Button(tr("Create folder …", "Ordner anlegen …")) { if connection.saveKit(geminiKey: geminiKey) { geminiKey = "" } }
                    .buttonStyle(.main)
                    .disabled(geminiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                savedButton(connection.kitFolder)
            }
        }
        step(4, tr("Start it", "Starten"),
             tr("In Terminal, inside that folder. The first start takes a minute or two. Then check the connection above.",
                "Im Terminal, in diesem Ordner. Der erste Start dauert ein bis zwei Minuten. Danach oben die Verbindung prüfen.")) {
            CodeBlock(text: connection.kitFolder.map { "cd \"\($0.path)\" && \(Snippets.compose)" } ?? Snippets.compose)
            hint(tr("With the first check the app makes itself a key that can only dictate. The master key stays in the folder's .env file.",
                    "Bei der ersten Prüfung holt sich die App einen Schlüssel, der nur diktieren darf. Der Hauptschlüssel bleibt in der Datei .env des Ordners."))
            hint(tr("On another machine: copy the folder there, put https in front, and enter that address above.",
                    "Auf einem anderen Gerät: Ordner dorthin kopieren, https davorsetzen und oben diese Adresse eintragen."))
        }
    }

    /// The oldest release litellm/test_relay.py passes on.
    static let minimumVersion = "1.81"

    private var googleButton: some View {
        Button(tr("Open Google AI Studio", "Google AI Studio öffnen")) {
            NSWorkspace.shared.open(URL(string: "https://aistudio.google.com/apikey")!)
        }
        .buttonStyle(.quiet)
    }

    @ViewBuilder
    private func savedButton(_ folder: URL?) -> some View {
        if let folder {
            Button(tr("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.open(folder) }.buttonStyle(.quiet)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func step<Content: View>(_ number: Int, _ title: String, _ text: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.violet)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.violet.opacity(0.15)))
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    hint(text)
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
