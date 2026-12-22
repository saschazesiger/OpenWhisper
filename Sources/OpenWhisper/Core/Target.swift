import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Where a dictation goes: straight to Google with the user's own key, or to a
// LiteLLM server that keeps that key to itself. The messages are the same
// either way. What differs is the address, the header and how a refusal
// looks, and all of that is here.

enum Target: Equatable, Sendable {
    case google(key: String)
    case server(ServerAddress, key: String)

    static let googlePath = "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
    /// Where the relay answers on the server. See litellm/openwhisper_live.py.
    static let serverPath = "/gemini/openwhisper/live?model=" + GeminiLive.model

    /// The tests put a stand-in here.
    private static let googleBase: String = {
        var base = ProcessInfo.processInfo.environment["OPENWHISPER_GEMINI_BASE"] ?? ""
        while base.hasSuffix("/") { base.removeLast() }
        return base.isEmpty ? "wss://generativelanguage.googleapis.com" : base
    }()

    var key: String {
        switch self {
        case .google(let key): return key
        case .server(_, let key): return key
        }
    }

    var url: URL {
        switch self {
        case .google:
            return URL(string: Self.googleBase + Self.googlePath)
                ?? URL(string: "wss://generativelanguage.googleapis.com" + Self.googlePath)!
        case .server(let server, _):
            return server.webSocketURL(Self.serverPath)
        }
    }

    var request: URLRequest {
        var request = URLRequest(url: url)
        switch self {
        // Never in the address: addresses end up in the logs of proxies.
        case .google(let key): request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .server(_, let key): request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        // For a WebSocket this is the longest silence, not the time to
        // connect. That one is watched in LiveSession.
        request.timeoutInterval = 900
        return request
    }

    // ------------------------------------------------------------ refusals

    // For Google the same mapping as in litellm/openwhisper_live.py, so that
    // the rest of the app does not care which way a dictation went.

    /// The connection was answered with an HTTP status instead of a WebSocket.
    func refusal(status: Int) -> LiveError {
        guard case .google = self else { return .refused(status: status) }
        let message = "Google answered HTTP \(status)."
        switch status {
        case 429: return .rejected(code: LiveError.quota, message: message)
        case 400..<500: return .rejected(code: LiveError.refusedByGoogle, message: message)
        default: return .rejected(code: LiveError.googleAway, message: message)
        }
    }

    /// The connection was closed with this code. Nil when that says nothing
    /// about the reason: a normal end, or no close frame at all.
    func closing(code: Int, reason: String) -> LiveError? {
        let isRefusal = [1003, 1007, 1008].contains(code)
        guard case .google = self else {
            guard isRefusal else { return nil }
            return .rejected(code: LiveError.refusedByGoogle, message: reason.isEmpty ? "Close code \(code)" : reason)
        }
        guard code > 1001, ![1005, 1006, 1015].contains(code) else { return nil }
        let message = reason.isEmpty ? "Google closed the session with code \(code)." : redacted(reason)
        if Self.isAboutQuota(reason) { return .rejected(code: LiveError.quota, message: message) }
        return .rejected(code: isRefusal ? LiveError.refusedByGoogle : LiveError.googleAway, message: message)
    }

    /// An error that arrived as a message. The relay already uses this app's
    /// codes, Google has its own.
    func failure(code: String, message: String) -> LiveError {
        guard case .google = self else { return .rejected(code: code, message: message) }
        let message = redacted(message)
        if code == "429" || Self.isAboutQuota(code) || Self.isAboutQuota(message) {
            return .rejected(code: LiveError.quota, message: message)
        }
        let isAway = code.hasPrefix("5") || ["UNAVAILABLE", "INTERNAL", "DEADLINE_EXCEEDED", "UNKNOWN"].contains(code)
        return .rejected(code: isAway ? LiveError.googleAway : LiveError.refusedByGoogle, message: message)
    }

    /// Google quotes the key in some refusals.
    func redacted(_ text: String) -> String {
        key.isEmpty ? text : text.replacingOccurrences(of: key, with: "***")
    }

    private static func isAboutQuota(_ text: String) -> Bool {
        let text = text.lowercased()
        return text.contains("quota") || text.contains("resource_exhausted")
    }
}
