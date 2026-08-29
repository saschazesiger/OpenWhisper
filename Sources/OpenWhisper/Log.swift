import AppKit
import CoreGraphics

// A short technical log at ~/Library/Logs/OpenWhisper.log.
//
// Permission problems on macOS are close to invisible from the outside: a
// switch can be on while the app is not trusted, and nothing anywhere says
// so. This writes down what the app asked and what macOS answered, which
// turns "it does not work" into something anyone can read.
//
// It never contains a transcript. Only events and permission states.

enum Log {
    static let url: URL = {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs.appendingPathComponent("OpenWhisper.log")
    }()

    private static let lock = NSLock()
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func write(_ message: String) {
        lock.lock()
        defer { lock.unlock() }

        let line = "\(stamp.string(from: Date()))  \(message)\n"
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""

        // Kept small enough to paste into an issue: past a hundred kilobytes
        // the oldest half goes.
        if text.utf8.count > 100_000 {
            let lines = text.components(separatedBy: "\n")
            text = lines.suffix(lines.count / 2).joined(separator: "\n")
        }

        // Rewritten whole rather than appended to. A log this small is not
        // worth a file handle that can fail quietly.
        try? (text + line).write(to: url, atomically: true, encoding: .utf8)
    }

    /// The block shown on the Help page and copied by its button.
    @MainActor
    static func snapshot() -> String {
        let preferences = Preferences.shared
        let monitor = HotkeyMonitor.shared
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"

        func yesNo(_ value: Bool) -> String { value ? "granted" : "MISSING" }

        return """
        OpenWhisper \(version)
        Path: \(Bundle.main.bundlePath)
        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)

        Accessibility:    \(yesNo(Permissions.hasAccessibility))
        Input monitoring: \(yesNo(Permissions.canListenToEvents))
        Microphone:       \(microphoneWord)

        Hotkey:   \(preferences.hotkey.label) (\(preferences.hotkey.kind.rawValue))
        Key tap:  \(monitor.isRunning ? "listening" : "not listening")\
        \(monitor.lastError.map { " — \($0)" } ?? "")
        Recovered from \(monitor.timeoutRecoveries) tap timeout(s)
        Hotkey paused: \(preferences.hotkeyPaused)

        Model:   \(preferences.model.isEmpty ? "none" : preferences.model)
        Rewrite: \(preferences.rewriteEnabled
                    ? "\(preferences.rewritePreset.rawValue) via \(preferences.effectiveRewriteModel)"
                    : "off")
        API key: \(preferences.hasKey ? "stored" : "missing")
        """
    }

    @MainActor
    private static var microphoneWord: String {
        switch Permissions.microphone {
        case .authorized:    return "granted"
        case .denied:        return "DENIED"
        case .restricted:    return "restricted"
        case .notDetermined: return "never asked"
        @unknown default:    return "unknown"
        }
    }

    /// Written at launch, so a log always starts with the full picture.
    @MainActor
    static func startup() {
        write("---- launched ----")
        for line in snapshot().components(separatedBy: "\n") where !line.isEmpty {
            write(line)
        }
    }
}
