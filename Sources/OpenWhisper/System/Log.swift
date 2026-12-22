import AppKit

// A short technical log at ~/Library/Logs/OpenWhisper.log.
//
// Never a transcript, never a key, never the server's address. Only what the
// app tried and what macOS and the server answered.

enum Log {
    static let url: URL = {
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("OpenWhisper.log")
    }()

    private static let queue = DispatchQueue(label: "openwhisper.log", qos: .utility)
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static func write(_ message: String) {
        let date = Date()
        queue.async {
            let line = Data("\(stamp.string(from: date))  \(message)\n".utf8)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                let size = (try? handle.seekToEnd()) ?? 0
                try? handle.write(contentsOf: line)
                if size > 300_000 { shorten() }
            } else {
                try? line.write(to: url)
            }
        }
    }

    private static func shorten() {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = text.components(separatedBy: "\n")
        try? lines.suffix(lines.count / 3).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// The block behind the "Copy diagnostics" button.
    @MainActor
    static func snapshot() -> String {
        let preferences = Preferences.shared
        let monitor = HotkeyMonitor.shared
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let connection: String
        switch preferences.target {
        case .google?: connection = "Google, key stored"
        case .server(let server, _)?:
            connection = "LiteLLM, \(server.isEncrypted ? "https" : "http"), \(server.isLocal ? "local" : "internet"), key stored"
        case nil: connection = preferences.usesServer ? "LiteLLM, address or key missing" : "Google, key missing"
        }
        return """
        OpenWhisper \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        Accessibility: \(Permissions.control)
        Hear keys:     \(Permissions.canListenToEvents)
        Microphone:    \(microphoneWord)
        Key:           \(preferences.hotkey.label), \(preferences.hotkeyPaused ? "paused" : monitor.isRunning ? "listening" : "NOT listening (\(monitor.lastError ?? "?"))")
        Tap timeouts:  \(monitor.listener.timeoutRecoveries)
        Connection:    \(connection), checked: \(preferences.isVerified)
        Language:      \(preferences.language.id.isEmpty ? "automatic" : preferences.language.id), \(preferences.verbatim ? "verbatim" : "smart"), \(preferences.vocabulary.count) words
        """
    }

    @MainActor
    private static var microphoneWord: String {
        switch Permissions.microphone {
        case .authorized: return "granted"
        case .denied: return "DENIED"
        case .restricted: return "restricted"
        case .notDetermined: return "never asked"
        @unknown default: return "unknown"
        }
    }

    @MainActor
    static func startup() {
        write("---- launched")
        for line in snapshot().components(separatedBy: "\n") { write(line) }
    }

    /// Before quitting: the last lines are the interesting ones.
    static func flush() { queue.sync {} }
}
