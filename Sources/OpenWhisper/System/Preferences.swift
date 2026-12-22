import Foundation
import Security
import SwiftUI

// ---------------------------------------------------------------- Keychain

/// The key for LiteLLM is the one secret this app holds, so it lives in the
/// login keychain and never in UserDefaults or in a log.
enum Keychain {
    private static let service = "OpenWhisper"
    private static let account = "litellm-api-key"

    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func readKey() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func writeKey(_ key: String) -> Bool {
        guard !key.isEmpty else {
            SecItemDelete(item as CFDictionary)
            return true
        }
        let value = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecSuccess { return true }
        SecItemDelete(item as CFDictionary)
        var add = item
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

// ---------------------------------------------------------------- Settings

/// Everything the user can change. Written through to UserDefaults at once,
/// so a crash never loses a setting.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()

    private let defaults = UserDefaults.standard

    // ---- Connection

    @Published var server: String { didSet { save(server, "server") } }
    @Published var apiKey: String {
        didSet { if !Demo.isOn, apiKey != oldValue { Keychain.writeKey(apiKey) } }
    }
    /// The address and key that last passed the whole check.
    @Published var isVerified: Bool { didSet { save(isVerified, "verified") } }

    // ---- Dictation

    @Published var hotkey: Hotkey {
        didSet {
            if let data = try? JSONEncoder().encode(hotkey) { save(data, "hotkey") }
            NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
        }
    }
    @Published var hotkeyPaused: Bool {
        didSet {
            save(hotkeyPaused, "hotkeyPaused")
            NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
        }
    }
    @Published var language: SpokenLanguage { didSet { save(language.id, "languageCode") } }
    /// Every word exactly as spoken, instead of cleaned up.
    @Published var verbatim: Bool { didSet { save(verbatim, "verbatim") } }
    @Published var vocabulary: [String] { didSet { save(vocabulary, "vocabulary") } }
    /// The unique id of a microphone. Empty: the app chooses.
    @Published var microphone: String { didSet { save(microphone, "microphone") } }

    // ---- Result

    @Published var autoPaste: Bool { didSet { save(autoPaste, "autoPaste") } }
    @Published var restoreClipboard: Bool { didSet { save(restoreClipboard, "restoreClipboard2") } }
    @Published var keepHistory: Bool { didSet { save(keepHistory, "keepHistory") } }

    // ---- Appearance

    /// The small bar stays on screen while nothing happens.
    @Published var showIdleBar: Bool { didSet { save(showIdleBar, "showIdleBar") } }
    @Published var showCard: Bool { didSet { save(showCard, "showCard") } }
    @Published var playSounds: Bool { didSet { save(playSounds, "playSounds") } }

    @Published var setupDone: Bool { didSet { save(setupDone, "setupDone") } }

    var hasConnection: Bool { ServerAddress(server) != nil && !apiKey.isEmpty }

    var target: LiveSession.Target? {
        guard let server = ServerAddress(server), !apiKey.isEmpty else { return nil }
        return .init(server: server, key: apiKey)
    }

    private init() {
        defaults.register(defaults: [
            "autoPaste": true, "restoreClipboard2": true, "playSounds": true,
            "keepHistory": true, "showIdleBar": true, "showCard": true,
        ])
        server = defaults.string(forKey: "server") ?? ""
        isVerified = defaults.bool(forKey: "verified")
        hotkeyPaused = defaults.bool(forKey: "hotkeyPaused")
        // Version 1 kept three things under other names.
        let hadVersion1 = defaults.object(forKey: "style") != nil || defaults.object(forKey: "model") != nil
        verbatim = defaults.object(forKey: "verbatim") as? Bool ?? (defaults.string(forKey: "style") == "verbatim")
        vocabulary = defaults.stringArray(forKey: "vocabulary") ?? []
        microphone = defaults.string(forKey: "microphone") ?? ""
        autoPaste = defaults.bool(forKey: "autoPaste")
        restoreClipboard = defaults.bool(forKey: "restoreClipboard2")
        keepHistory = defaults.bool(forKey: "keepHistory")
        showIdleBar = defaults.object(forKey: "showIndicator") as? Bool == false && !Self.isStored("showIdleBar")
            ? false : defaults.bool(forKey: "showIdleBar")
        showCard = defaults.bool(forKey: "showCard")
        playSounds = defaults.bool(forKey: "playSounds")
        setupDone = defaults.bool(forKey: "setupDone")

        if let code = defaults.string(forKey: "languageCode") {
            language = SpokenLanguage.find(code)
        } else if let old = defaults.string(forKey: "language"), let known = SpokenLanguage.fromOldName(old) {
            language = known
        } else if hadVersion1 {
            language = SpokenLanguage.find("")
        } else {
            language = SpokenLanguage.ofSystem()
        }
        if let data = defaults.data(forKey: "hotkey"),
           let saved = try? JSONDecoder().decode(Hotkey.self, from: data), saved.isUsable {
            hotkey = saved
        } else {
            hotkey = .rightCommand
        }
        apiKey = Demo.isOn ? "" : (Keychain.readKey() ?? "")

        // The end-to-end test in CI starts the real app without a user.
        let environment = ProcessInfo.processInfo.environment
        if let address = environment["OPENWHISPER_SERVER"], let key = environment["OPENWHISPER_KEY"] {
            server = address
            apiKey = key
        }
        if Demo.isOn { Demo.prepare(self) }
    }

    /// Set by the user, not merely a default.
    private static func isStored(_ key: String) -> Bool {
        Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }?[key] != nil
    }

    private func save(_ value: Any, _ key: String) {
        guard !Demo.isOn else { return }
        defaults.set(value, forKey: key)
    }
}

extension Notification.Name {
    static let hotkeyChanged = Notification.Name("OpenWhisper.hotkeyChanged")
}
