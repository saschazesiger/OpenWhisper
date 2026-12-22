import SwiftUI

/// What is typed into the connection form, and what the check says about it.
///
/// The form works on a copy. Only a connection that works replaces the one in
/// use, so looking around in the form can break nothing.
@MainActor
final class ConnectionModel: ObservableObject {
    static let shared = ConnectionModel()

    enum State: Equatable {
        case untested, running, success
        case failure(ConnectionProblem)
    }

    @Published private(set) var usesServer = false
    @Published private(set) var googleKey = ""
    @Published private(set) var server = ""
    @Published private(set) var apiKey = ""
    @Published private(set) var state = State.untested

    /// Counts the checks, so that a late answer to an old one is ignored.
    private var run = 0
    private var waiting: DispatchWorkItem?
    /// The key fields the user emptied. An empty field alone does not mean
    /// that: the key that is not in use is only fetched when it is looked at.
    private var emptied: Set<Keychain.Account> = []

    /// A used-up quota is no reason to stop: the key itself is fine.
    var isConnected: Bool { state == .success || state == .failure(.geminiQuota) }

    /// Fills the form with the connection in use.
    func load() {
        let preferences = Preferences.shared
        usesServer = preferences.usesServer
        googleKey = preferences.googleKey
        server = preferences.server
        apiKey = preferences.apiKey
        emptied = []
        settle()
    }

    /// The form is left. Whoever empties a key field and goes wants the key
    /// gone from this Mac. Not on every keystroke: a field is empty for a
    /// moment before the next key is pasted, too.
    func leave() {
        emptied.forEach(Preferences.shared.forgetKey)
        emptied = []
    }

    /// Freezes a moment for the screenshots.
    func pose(_ state: State, usesServer: Bool) {
        guard Demo.isOn else { return }
        self.usesServer = usesServer
        self.state = state
    }

    // ------------------------------------------------------------ typing

    func use(server isServer: Bool) {
        usesServer = isServer
        let preferences = Preferences.shared
        if isServer, apiKey.isEmpty, !emptied.contains(.server) { apiKey = preferences.storedKey(.server) }
        if !isServer, googleKey.isEmpty, !emptied.contains(.google) { googleKey = preferences.storedKey(.google) }
        settle()
    }

    func edit(server text: String) {
        guard text != server else { return }
        server = text
        settle()
    }

    func edit(apiKey text: String) {
        guard text != apiKey else { return }
        apiKey = text
        note(text, .server)
        settle()
    }

    /// Pasting is all it takes. Whoever types gets a moment to finish.
    func edit(googleKey text: String) {
        guard text != googleKey else { return }
        let isPasted = abs(text.count - googleKey.count) != 1
        googleKey = text
        note(text, .google)
        settle()
        guard Self.clean(text).count >= 20, state == .untested else { return }
        // At once, or the button for checking would flash up in between.
        if isPasted { check(); return }
        let work = DispatchWorkItem { [weak self] in self?.check() }
        waiting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func note(_ text: String, _ account: Keychain.Account) {
        if Self.clean(text).isEmpty { emptied.insert(account) } else { emptied.remove(account) }
    }

    /// Every change makes the last result worthless, except when it leads
    /// back to the connection in use.
    private func settle() {
        run += 1
        waiting?.cancel()
        let preferences = Preferences.shared
        state = preferences.isVerified && target != nil && target == preferences.target ? .success : .untested
    }

    private var target: Target? {
        guard usesServer else {
            let key = Self.clean(googleKey)
            return key.isEmpty ? nil : .google(key: key)
        }
        let key = Self.clean(apiKey)
        guard let address = ServerAddress(server), !key.isEmpty else { return nil }
        return .server(address, key: key)
    }

    /// Keys have no blanks. Those come from copying.
    private static func clean(_ key: String) -> String { key.filter { !$0.isWhitespace } }

    // ------------------------------------------------------------ check

    var canCheck: Bool {
        let isFilled = usesServer ? !server.isEmpty && !Self.clean(apiKey).isEmpty : !Self.clean(googleKey).isEmpty
        return isFilled && state != .running
    }

    func check() {
        guard canCheck else { return }
        waiting?.cancel()
        guard let target else {
            state = .failure(.badAddress)
            return
        }
        run += 1
        let current = run
        state = .running
        Task {
            let (result, address) = await ConnectionCheck.run(target) { _ in }
            guard run == current else { return }
            finish(result, of: target, at: address)
        }
    }

    private func finish(_ result: ConnectionCheck.Result, of target: Target, at address: ServerAddress?) {
        let preferences = Preferences.shared
        switch result {
        case .success(let milliseconds):
            state = .success
            Log.write("connection check: fine, \(milliseconds) ms")
            announce(tr("Connected", "Verbunden"))
        case .failure(let problem):
            state = .failure(problem)
            Log.write("connection check: failed at \(problem.step)")
            let text = ProblemText(problem, usesServer: usesServer)
            announce(text.title + ". " + text.detail)
            if !isConnected, !problem.isPassing, target == preferences.target { preferences.isVerified = false }
        }
        guard isConnected else { return }

        switch target {
        case .google(let key):
            googleKey = key
            preferences.googleKey = key
        case .server(let typed, let key):
            // The address the way it is really used.
            server = (address ?? typed).text
            apiKey = key
            preferences.server = server
            preferences.apiKey = key
        }
        preferences.usesServer = usesServer
        preferences.isVerified = true
    }
}

// ---------------------------------------------------------------- Words for problems

struct ProblemText {
    let title: String
    let detail: String

    init(_ problem: ConnectionProblem, usesServer: Bool) {
        switch problem {
        case .badAddress:
            title = tr("This is not an address", "Das ist keine Adresse")
            detail = tr("It should look like https://litellm.example.com or http://192.168.1.20:4000.",
                        "Sie sollte aussehen wie https://litellm.example.com oder http://192.168.1.20:4000.")
        case .hostNotFound:
            title = tr("No server with this name", "Kein Server mit diesem Namen")
            detail = tr("Check the spelling. Does the server need a VPN?", "Prüfe die Schreibweise. Braucht der Server ein VPN?")
        case .certificate:
            title = tr("The certificate is not trusted", "Dem Zertifikat wird nicht vertraut")
            detail = tr("It is expired, made for another name, or self-signed.",
                        "Es ist abgelaufen, für einen anderen Namen ausgestellt oder selbst signiert.")
        case .notEncrypted:
            title = tr("This port does not speak https", "Dieser Port spricht kein https")
            detail = tr("In your own network start the address with http://.", "Schreib die Adresse im eigenen Netz mit http:// am Anfang.")
        case .redirected(let target):
            title = tr("The server points to another address", "Der Server verweist auf eine andere Adresse")
            detail = tr("Enter the address where LiteLLM itself answers. The server points to \(target)",
                        "Trag die Adresse ein, unter der LiteLLM selbst antwortet. Der Server verweist auf \(target)")
        case .noAnswer(let why):
            if usesServer {
                title = tr("The server does not answer", "Der Server antwortet nicht")
                detail = tr("Is LiteLLM running, and is the port right (usually 4000)?", "Läuft LiteLLM, und stimmt der Port (meist 4000)?")
                    + (why.isEmpty ? "" : " " + why)
            } else {
                title = tr("No connection", "Keine Verbindung")
                detail = tr("Google cannot be reached. Is this Mac online?", "Google ist nicht erreichbar. Ist dieser Mac online?")
            }
        case .notLiteLLM(let status):
            title = tr("Something else answers there", "Dort antwortet etwas anderes")
            detail = tr("A server is running at this address, but it is not LiteLLM (status \(status)). Is a sub-path or a port missing?",
                        "Unter dieser Adresse läuft ein Server, aber nicht LiteLLM (Status \(status)). Fehlt ein Unterpfad oder ein Port?")
        case .serverError(let status):
            title = tr("The server reports error \(status)", "Der Server meldet Fehler \(status)")
            detail = tr("LiteLLM is probably still starting. Look at its log.", "Wahrscheinlich startet LiteLLM noch. Ein Blick in sein Log hilft.")
        case .keyRefused(let why):
            title = tr("LiteLLM refuses the key", "LiteLLM lehnt den Schlüssel ab")
            detail = tr("Is it complete, still valid, and allowed for the model \(GeminiLive.model)?",
                        "Ist er vollständig, noch gültig und für das Modell \(GeminiLive.model) erlaubt?")
                + (why.isEmpty ? "" : " " + tr("LiteLLM says: ", "LiteLLM sagt: ") + why)
        case .relayMissing:
            title = tr("The extension is missing", "Die Erweiterung fehlt")
            detail = tr("LiteLLM accepts the key, but runs without openwhisper_live.py. Add it, then restart LiteLLM.",
                        "LiteLLM akzeptiert den Schlüssel, läuft aber ohne openwhisper_live.py. Ergänze die Datei und starte LiteLLM neu.")
        case .relayOutdated:
            title = tr("The extension is too old", "Die Erweiterung ist zu alt")
            detail = tr("Replace openwhisper_live.py on the server, then restart LiteLLM.",
                        "Ersetze openwhisper_live.py auf dem Server und starte LiteLLM neu.")
        case .geminiKeyMissing:
            title = tr("The server has no Gemini key", "Dem Server fehlt der Gemini-Schlüssel")
            detail = tr("Set GEMINI_API_KEY where LiteLLM runs, then restart it.", "Setze GEMINI_API_KEY dort, wo LiteLLM läuft, und starte es neu.")
        case .geminiKeyRefused(let why):
            if usesServer {
                title = tr("Google refuses the server's key", "Google lehnt den Schlüssel des Servers ab")
                detail = tr("Check GEMINI_API_KEY on the server. Google says: ", "Prüfe GEMINI_API_KEY auf dem Server. Google sagt: ") + why
            } else {
                title = tr("Google refuses the key", "Google lehnt den Schlüssel ab")
                detail = tr("Copy it again, all of it. Google says: ", "Kopier ihn nochmal, und zwar ganz. Google sagt: ") + why
            }
        case .geminiUnreachable(let why):
            if usesServer {
                title = tr("The server does not reach Google", "Der Server erreicht Google nicht")
                detail = tr("It needs access to generativelanguage.googleapis.com, port 443. ",
                            "Er braucht Zugriff auf generativelanguage.googleapis.com, Port 443. ") + why
            } else {
                title = tr("Google does not answer", "Google antwortet nicht")
                detail = tr("This often passes by itself. Try again in a moment.", "Oft geht das von selbst vorbei. Versuch es gleich nochmal.")
            }
        case .geminiQuota:
            title = tr("Connected, but the quota is used up", "Verbunden, aber das Kontingent ist aufgebraucht")
            detail = tr("Google's free tier has limits per minute and per day. Try again later, or switch on billing in Google AI Studio.",
                        "Googles Gratiskontingent gilt pro Minute und pro Tag. Versuch es später nochmal oder aktiviere in Google AI Studio die Abrechnung.")
        case .noWebSocket(let status):
            title = tr("WebSockets do not get through", "WebSockets kommen nicht durch")
            detail = tr("Normal requests work, the live connection does not. The reverse proxy in front of LiteLLM has to pass it on.",
                        "Normale Anfragen gehen, die Live-Verbindung nicht. Der Reverse Proxy vor LiteLLM muss sie durchlassen.")
                + (status.map { " (\($0))" } ?? "")
        case .liveFailed(let why):
            title = tr("The connection broke off", "Die Verbindung brach ab")
            detail = why
        }
    }
}
