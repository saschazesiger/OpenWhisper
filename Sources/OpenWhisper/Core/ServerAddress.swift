import Foundation

// The address of the LiteLLM server, as people type it.
//
// "litellm.example.com", "192.168.1.20:4000", "https://host/ui/" and
// "http://localhost:4000/v1" all name a server without a doubt, so all of
// them are accepted and turned into the same clean form.

struct ServerAddress: Equatable {
    let base: URL

    init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }

        let lowered = text.lowercased()
        if lowered.hasPrefix("wss://") { text = "https://" + text.dropFirst(6) }
        else if lowered.hasPrefix("ws://") { text = "http://" + text.dropFirst(5) }
        else if !lowered.contains("://") {
            text = (Self.isLocal(Self.host(of: text)) ? "http://" : "https://") + text
        }

        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty, host.contains(where: { $0.isLetter || $0.isNumber })
        else { return nil }

        parts.scheme = scheme
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        // Copied from the browser or from an OpenAI-style setting.
        for ending in ["/ui/login", "/ui", "/v1"] where path.lowercased().hasSuffix(ending) {
            path.removeLast(ending.count)
            break
        }
        while path.hasSuffix("/") { path.removeLast() }
        parts.path = path
        guard let url = parts.url else { return nil }
        base = url
    }

    var text: String { base.absoluteString }
    var host: String { base.host ?? "" }
    var isEncrypted: Bool { base.scheme == "https" }
    var isLocal: Bool { Self.isLocal(host) }

    func url(_ path: String) -> URL {
        URL(string: base.absoluteString + path) ?? base
    }

    func webSocketURL(_ path: String) -> URL {
        // "http" becomes "ws", "https" becomes "wss".
        URL(string: "ws" + base.absoluteString.dropFirst(4) + path) ?? base
    }

    private static func host(of text: String) -> String {
        if text.hasPrefix("[") { return String(text.dropFirst().prefix { $0 != "]" }) }
        return String(text.prefix { $0 != "/" && $0 != ":" })
    }

    /// Reached without the internet: this Mac, the home network, a VPN.
    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") || host.hasSuffix(".lan")
            || host == "fritz.box" || host.hasSuffix(".fritz.box") || host.hasSuffix(".internal") || host.hasSuffix(".home.arpa") { return true }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        if numbers.count == 4, numbers.allSatisfy({ $0 != nil }) {
            let n = numbers.compactMap { $0 }
            return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168)
                || (n[0] == 172 && (16...31).contains(n[1]))
                || (n[0] == 100 && (64...127).contains(n[1]))      // Tailscale
                || (n[0] == 169 && n[1] == 254)
        }
        if host.hasPrefix("fd") || host.hasPrefix("fe80:"), host.contains(":") { return true }
        return !host.contains(".") && !host.contains(":")
    }
}
