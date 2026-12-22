import Foundation
import Security
import SwiftUI

// ---------------------------------------------------------------- Keychain

/// The keys are the only secrets this app holds, so they live in the login
/// keychain and never in UserDefaults or in a log.
enum Keychain {
    enum Account: String {
        case google = "gemini-api-key"
        case server = "litellm-api-key"
    }

    private static let service = "OpenWhisper"

    private static func item(_ account: Account) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account.rawValue]
    }

    static func read(_ account: Account) -> String? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func write(_ key: String, _ account: Account) -> Bool {
        let item = item(account)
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

    /// Started by a test or for the screenshots. Such a copy brings its own
    /// connection, and nothing of it may reach the real settings.
    nonisolated static let isTrial: Bool = {
        let environment = ProcessInfo.processInfo.environment
        return Demo.isOn || environment["OPENWHISPER_SERVER"] != nil || environment["OPENWHISPER_GOOGLE_KEY"] != nil
    }()

    // ---- Connection

    /// Through a LiteLLM server of one's own instead of straight to Google.
    @Published var usesServer: Bool { didSet { save(usesServer, "usesServer") } }
    @Published var googleKey: String {
        didSet { if !Self.isTrial, googleKey != oldValue { Keychain.write(googleKey, .google) } }
    }
    @Published var server: String { didSet { save(server, "server") } }
    @Published var apiKey: String {
        didSet { if !Self.isTrial, apiKey != oldValue { Keychain.write(apiKey, .server) } }
    }
    /// The connection that is stored has passed the check.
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
    @Published var keepHistory: Bool {
        didSet {
            save(keepHistory, "keepHistory")
            // Without a history, recordings that were not sent go sooner.
            History.shared.tidyUp()
        }
    }

    // ---- Appearance

    /// The small bar stays on screen while nothing happens.
    @Published var showIdleBar: Bool { didSet { save(showIdleBar, "showIdleBar") } }
    @Published var showCard: Bool { didSet { save(showCard, "showCard") } }
    @Published var playSounds: Bool { didSet { save(playSounds, "playSounds") } }

    @Published var setupDone: Bool { didSet { save(setupDone, "setupDone") } }

    var hasConnection: Bool { target != nil }

    /// Where dictations go. Nil until there is a key.
    var target: Target? {
        guard usesServer else { return googleKey.isEmpty ? nil : .google(key: googleKey) }
        guard let server = ServerAddress(server), !apiKey.isEmpty else { return nil }
        return .server(server, key: apiKey)
    }

    /// The key that is not in use right now. Fetched only when somebody looks
    /// at it: after an update macOS may ask before it hands a key out, and
    /// once is enough.
    func storedKey(_ account: Keychain.Account) -> String {
        let known = account == .google ? googleKey : apiKey
        return known.isEmpty && !Self.isTrial ? Keychain.read(account) ?? "" : known
    }

    /// Deletes a key, also one that was never fetched.
    func forgetKey(_ account: Keychain.Account) {
        if account == .google { googleKey = "" } else { apiKey = "" }
        if !Self.isTrial { Keychain.write("", account) }
        if usesServer == (account == .server) { isVerified = false }
    }

    private init() {
        defaults.register(defaults: [
            "autoPaste": true, "playSounds": true,
            "keepHistory": true, "showIdleBar": true, "showCard": true,
        ])
        let address = defaults.string(forKey: "server") ?? ""
        // Before version 2.1 there was only the server.
        let isServer = defaults.object(forKey: "usesServer") as? Bool ?? !address.isEmpty
        server = address
        usesServer = isServer
        isVerified = defaults.bool(forKey: "verified")
        hotkeyPaused = defaults.bool(forKey: "hotkeyPaused")
        // Version 1 kept three things under other names.
        let hadVersion1 = defaults.object(forKey: "style") != nil || defaults.object(forKey: "model") != nil
        verbatim = defaults.object(forKey: "verbatim") as? Bool ?? (defaults.string(forKey: "style") == "verbatim")
        vocabulary = defaults.stringArray(forKey: "vocabulary") ?? []
        microphone = defaults.string(forKey: "microphone") ?? ""
        autoPaste = defaults.bool(forKey: "autoPaste")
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
        googleKey = isServer || Self.isTrial ? "" : Keychain.read(.google) ?? ""
        apiKey = !isServer || Self.isTrial ? "" : Keychain.read(.server) ?? ""

        // The end-to-end test in CI starts the real app without a user.
        let environment = ProcessInfo.processInfo.environment
        if let address = environment["OPENWHISPER_SERVER"], let key = environment["OPENWHISPER_KEY"] {
            usesServer = true
            server = address
            apiKey = key
        } else if let key = environment["OPENWHISPER_GOOGLE_KEY"] {
            usesServer = false
            googleKey = key
        }
        if Demo.isOn { Demo.prepare(self) }
    }

    /// Set by the user, not merely a default.
    private static func isStored(_ key: String) -> Bool {
        Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }?[key] != nil
    }

    private func save(_ value: Any, _ key: String) {
        guard !Self.isTrial else { return }
        defaults.set(value, forKey: key)
    }
}

extension Notification.Name {
    static let hotkeyChanged = Notification.Name("OpenWhisper.hotkeyChanged")
}
