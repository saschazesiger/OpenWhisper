import AppKit
import Security
import SwiftUI

/// The state of the connection form. Shared, so that setup and the page show
/// the same thing.
@MainActor
final class ConnectionModel: ObservableObject {
    static let shared = ConnectionModel()

    enum State: Equatable {
        case untested, running
        case success(milliseconds: Int)
        case failure(ConnectionProblem)
    }

    @Published var state = State.untested
    @Published var reached: Set<ConnectionStep> = []
    @Published var extensionFolder: URL?
    @Published var kitFolder: URL?
    @Published var saveError: String?

    private var run = 0

    /// Typing makes the last result worthless.
    func edited() {
        run += 1
        if state != .untested { state = .untested }
        reached = []
        Preferences.shared.isVerified = false
    }

    func check() async {
        run += 1
        let current = run
        let preferences = Preferences.shared
        preferences.server = preferences.server.trimmingCharacters(in: .whitespacesAndNewlines)
        preferences.apiKey = preferences.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // Show the address the way it is really used.
        if let address = ServerAddress(preferences.server) { preferences.server = address.text }
        withAnimation(Motion.soft) { state = .running; reached = [] }

        let (result, server) = await ConnectionCheck.run(address: preferences.server, key: preferences.apiKey) { step in
            DispatchQueue.main.async {
                guard self.run == current else { return }
                withAnimation(Motion.morph) { _ = self.reached.insert(step) }
            }
        }
        guard run == current else { return }
        if let server, server.text != preferences.server { preferences.server = server.text }
        // The server built by this app came with its master key. For everyday
        // use one that can only dictate is enough.
        if case .success = result, let server, preferences.apiKey.hasPrefix(Self.masterPrefix) {
            let limited = await ConnectionCheck.makeLimitedKey(server: server, master: preferences.apiKey)
            guard run == current else { return }
            if let limited { preferences.apiKey = limited }
            Log.write(limited == nil ? "no limited key, the master key stays in use" : "master key replaced by a limited one")
        }
        // Let the last tick be seen before the summary.
        try? await Task.sleep(nanoseconds: 120_000_000)
        guard run == current else { return }
        withAnimation(Motion.morph) {
            switch result {
            case .success(let time):
                state = .success(milliseconds: time)
                preferences.isVerified = true
                Log.write("connection check: fine, \(time) ms")
            case .failure(let problem):
                state = .failure(problem)
                preferences.isVerified = false
                Log.write("connection check: failed at \(problem.step)")
            }
        }
    }

    // ------------------------------------------------------------ files

    static func resource(_ name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "server") { return url }
        // The screenshot tool runs from the repository, without a bundle.
        let local = URL(fileURLWithPath: "litellm/\(name)")
        return Demo.isOn && FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    func saveExtension() {
        guard let source = Self.resource("openwhisper_live.py") else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "openwhisper_live.py"
        panel.message = tr("Put the file next to the config.yaml of your LiteLLM server.",
                           "Leg die Datei neben die config.yaml deines LiteLLM-Servers.")
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            try Data(contentsOf: source).write(to: target, options: .atomic)
            extensionFolder = target.deletingLastPathComponent()
            saveError = nil
        } catch { saveError = error.localizedDescription }
    }

    /// Everything for a server of one's own: LiteLLM, database, extension and
    /// passwords. What remains is one command.
    /// Returns whether it did.
    func saveKit(geminiKey: String) -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = tr("Save here", "Hier sichern")
        panel.message = tr("A folder “openwhisper-server” will be created here.", "Hier wird ein Ordner «openwhisper-server» angelegt.")
        guard panel.runModal() == .OK, let parent = panel.url else { return false }
        let folder = parent.appendingPathComponent("openwhisper-server", isDirectory: true)
        guard !FileManager.default.fileExists(atPath: folder.path) else {
            // It may hold the password of a running server.
            saveError = tr("There is already a folder “openwhisper-server”. Please choose another place.",
                           "Dort gibt es schon einen Ordner «openwhisper-server». Bitte wähle einen anderen Ort.")
            return false
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["openwhisper_live.py", "config.yaml", "docker-compose.yml"] {
                guard let source = Self.resource(name) else { throw CocoaError(.fileNoSuchFile) }
                try Data(contentsOf: source).write(to: folder.appendingPathComponent(name))
            }
            let master = Self.masterPrefix + Self.secret()
            let environment = """
            # Created by OpenWhisper. Keep this file private.
            GEMINI_API_KEY=\(geminiKey.trimmingCharacters(in: .whitespacesAndNewlines))
            LITELLM_MASTER_KEY=\(master)
            LITELLM_SALT_KEY=sk-\(Self.secret())
            POSTGRES_PASSWORD=\(Self.secret())
            # Its own name, so that this folder never meets the database of an older one.
            COMPOSE_PROJECT_NAME=openwhisper-\(Self.secret().prefix(8))

            """
            let file = folder.appendingPathComponent(".env")
            guard FileManager.default.createFile(atPath: file.path, contents: Data(environment.utf8),
                                                 attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            kitFolder = folder
            saveError = nil
            edited()
            Preferences.shared.server = "http://localhost:4000"
            Preferences.shared.apiKey = master
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    private static let masterPrefix = "sk-master-"

    private static func secret() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.prefix(8)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
