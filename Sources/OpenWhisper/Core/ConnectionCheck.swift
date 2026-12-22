import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Tests the whole way from this Mac to Gemini.
//
// With a key from Google that is one step: open a session and see. With a
// LiteLLM server in between, "it does not work" has five different causes
// with five different cures. The check walks along the way and stops at the
// first step that fails, so the form can say what to do about exactly that one.

enum ConnectionStep: Int, CaseIterable, Comparable {
    case server, key, relay, gemini, live
    static func < (a: ConnectionStep, b: ConnectionStep) -> Bool { a.rawValue < b.rawValue }
}

enum ConnectionProblem: Equatable {
    case badAddress
    /// No answer. `detail` is what the system said.
    case noAnswer(detail: String)
    case hostNotFound
    case certificate
    /// The address says https, the port speaks http.
    case notEncrypted
    /// The server sends us elsewhere, and not just from http to https.
    case redirected(to: String)
    /// Something answers, but it is not LiteLLM.
    case notLiteLLM(status: Int)
    /// Wrong, expired, over budget, or not allowed to use the model.
    case keyRefused(detail: String)
    case relayMissing
    case relayOutdated
    case geminiKeyMissing
    case geminiKeyRefused(detail: String)
    case geminiUnreachable(detail: String)
    case geminiQuota
    /// Plain requests pass, the WebSocket does not: a reverse proxy.
    case noWebSocket(status: Int?)
    case liveFailed(detail: String)
    case serverError(status: Int)

    var step: ConnectionStep {
        switch self {
        case .badAddress, .noAnswer, .hostNotFound, .certificate, .notEncrypted, .redirected, .notLiteLLM, .serverError: return .server
        case .keyRefused: return .key
        case .relayMissing, .relayOutdated: return .relay
        case .geminiKeyMissing, .geminiKeyRefused, .geminiUnreachable, .geminiQuota: return .gemini
        case .noWebSocket, .liveFailed: return .live
        }
    }

    /// Says something about the network right now and nothing about the
    /// connection: it works again as soon as the other side is back.
    var isPassing: Bool {
        switch self {
        case .noAnswer, .hostNotFound, .geminiUnreachable, .serverError: return true
        default: return false
        }
    }
}

enum ConnectionCheck {
    static let healthPath = "/gemini/openwhisper/health"
    static let livePath = "/gemini/openwhisper/live"
    /// The version of litellm/openwhisper_live.py this app needs.
    static let relayVersion = 1

    enum Result: Equatable {
        case success(milliseconds: Int)
        case failure(ConnectionProblem)
    }

    /// `reached` is called on the way, once for every step that is fine. To
    /// Google there is only the last one.
    static func run(_ target: Target,
                    reached: @escaping @Sendable (ConnectionStep) -> Void) async -> (result: Result, server: ServerAddress?) {
        if case .server(let server, let key) = target {
            return await run(address: server.text, key: key, reached: reached)
        }
        do {
            let time = try await checkLive(target)
            reached(.live)
            return (.success(milliseconds: time), nil)
        } catch let problem as Problem {
            return (.failure(problem.what), nil)
        } catch {
            return (.failure(.liveFailed(detail: target.redacted(error.localizedDescription))), nil)
        }
    }

    /// The same for a server, with the address as it was typed. It comes back
    /// too: a server that insists on https is asked that way from then on.
    static func run(address: String, key: String,
                    reached: @escaping @Sendable (ConnectionStep) -> Void) async -> (result: Result, server: ServerAddress?) {
        guard let typed = ServerAddress(address) else { return (.failure(.badAddress), nil) }
        var server = typed
        do {
            server = try await findLiteLLM(typed)
            reached(.server)
            try await checkRelay(server: server, key: key, reached: reached)
            let time = try await checkLive(.server(server, key: key))
            reached(.gemini)
            reached(.live)
            return (.success(milliseconds: time), server)
        } catch let problem as Problem {
            return (.failure(problem.what), server)
        } catch {
            return (.failure(.liveFailed(detail: error.localizedDescription)), server)
        }
    }

    /// A dictation was refused. Why? Nil: right now nothing is wrong.
    static func reason(server: ServerAddress, key: String) async -> ConnectionProblem? {
        do {
            try await checkRelay(server: findLiteLLM(server), key: key, reached: { _ in })
            return nil
        } catch { return (error as? Problem)?.what }
    }

    private struct Problem: Error { let what: ConnectionProblem }

    // ------------------------------------------------------------ over HTTP

    /// Asks without the key, so a wrong address never gets to see it.
    private static func findLiteLLM(_ server: ServerAddress) async throws -> ServerAddress {
        let path = "/health/liveliness"
        let (status, body, location) = try await get(server.url(path), key: nil)
        if (300..<400).contains(status) {
            guard let location, let target = URL(string: location, relativeTo: server.url(path))?.absoluteURL,
                  target.scheme == "https", target.host?.lowercased() == server.host.lowercased(), target.path.hasSuffix(path),
                  let secure = ServerAddress(String(target.absoluteString.dropLast(path.count))), !server.isEncrypted
            else { throw Problem(what: .redirected(to: String((location ?? "?").prefix(200)))) }
            return try await findLiteLLM(secure)
        }
        if status >= 500 { throw Problem(what: .serverError(status: status)) }
        // Many a web page answers 200 to everything. LiteLLM says a sentence.
        guard status == 200, String(decoding: body.prefix(200), as: UTF8.self).lowercased().contains("alive") else {
            throw Problem(what: .notLiteLLM(status: status))
        }
        return server
    }

    private static func checkRelay(server: ServerAddress, key: String,
                                   reached: @Sendable (ConnectionStep) -> Void) async throws {
        let (status, body, _) = try await get(server.url(healthPath), key: key)
        let answer = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]

        if status == 200, answer?["service"] as? String == "openwhisper-live" {
            reached(.key)
            guard answer?["version"] as? Int ?? 0 >= relayVersion else { throw Problem(what: .relayOutdated) }
            reached(.relay)
            guard answer?["gemini_key"] as? Bool == true else { throw Problem(what: .geminiKeyMissing) }
            return
        }

        // Without the extension LiteLLM's own /gemini route answers, and that
        // refuses every key. So ask the extension something that needs no
        // key: if it is there, the refusal was about the key.
        let (installed, _, _) = try await get(server.url(livePath), key: nil)
        if installed == 426 {
            // The database with the keys is down. The key may be fine.
            if status >= 500 { throw Problem(what: .serverError(status: status)) }
            throw Problem(what: .keyRefused(detail: message(in: answer)))
        }
        // It is not there. Say so only if the key itself is fine, because the
        // key comes first.
        let (models, said, _) = try await get(server.url("/v1/models"), key: key)
        let refusal = (try? JSONSerialization.jsonObject(with: said)) as? [String: Any]
        if [400, 401, 403].contains(models), !isAboutRoute(refusal) {
            throw Problem(what: .keyRefused(detail: message(in: refusal)))
        }
        // Without its database LiteLLM can not say anything about the key.
        if models >= 500 { throw Problem(what: .serverError(status: models)) }
        reached(.key)
        throw Problem(what: .relayMissing)
    }

    /// A key made for dictation only may not list the models. LiteLLM then
    /// complains about the address and not about the key.
    private static func isAboutRoute(_ answer: [String: Any]?) -> Bool {
        let text = message(in: answer).lowercased()
        return text.contains("route") && text.contains("allowed")
    }

    /// LiteLLM's own words, such as "Budget has been exceeded".
    private static func message(in answer: [String: Any]?) -> String {
        let error = answer?["error"] as? [String: Any]
        let text = error?["message"] as? String ?? answer?["detail"] as? String ?? ""
        return String(text.split(separator: "\n").first?.prefix(240) ?? "")
    }

    private static let network: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration, delegate: NoRedirects.shared, delegateQueue: nil)
    }()

    private static func get(_ url: URL, key: String?) async throws -> (Int, Data, location: String?) {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await network.data(for: request)
            let answer = response as? HTTPURLResponse
            return (answer?.statusCode ?? 0, data, answer?.value(forHTTPHeaderField: "Location"))
        } catch {
            throw Problem(what: describe(error))
        }
    }

    static func describe(_ error: Error) -> ConnectionProblem {
        guard let error = error as? URLError else { return .noAnswer(detail: error.localizedDescription) }
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed: return .hostNotFound
        case .secureConnectionFailed: return .notEncrypted
        case .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot: return .certificate
        default: return .noAnswer(detail: error.localizedDescription)
        }
    }

    // ------------------------------------------------------------ live

    /// Opens a real session and waits until Gemini is ready to listen.
    /// Returns how long that took, in milliseconds.
    private static func checkLive(_ target: Target) async throws -> Int {
        let queue = DispatchQueue(label: "openwhisper.check")
        let started = DispatchTime.now()
        let holder = Holder()
        let failure: LiveError? = await withCheckedContinuation { continuation in
            queue.async {
                let once = Once(continuation)
                let session = LiveSession(
                    target: target,
                    setup: GeminiLive.setup(mode: .smart, languages: [], vocabulary: []),
                    queue: queue
                ) { event in
                    switch event {
                    // Gemini checks its key only after it has accepted the
                    // connection, so a refusal may follow a moment later.
                    case .ready: queue.asyncAfter(deadline: .now() + 0.35) { once.finish(nil) }
                    case .closed(let error): once.finish(error)
                    default: break
                    }
                }
                holder.session = session
                session.open()
            }
        }
        let time = Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000) - 350
        queue.async { holder.session?.close() }
        guard let failure else { return max(1, time) }
        throw Problem(what: problem(from: failure, of: target))
    }

    private static func problem(from error: LiveError, of target: Target) -> ConnectionProblem {
        switch error {
        // The key was fine a moment ago, so this is about the model.
        case .refused(let status) where status == 401 || status == 403:
            return .keyRefused(detail: "")
        case .refused(let status):
            return .noWebSocket(status: status)
        case .rejected(let code, let message):
            switch code {
            case "gemini_key_missing": return .geminiKeyMissing
            case LiveError.quota: return .geminiQuota
            case LiveError.googleAway: return .geminiUnreachable(detail: message)
            case LiveError.refusedByGoogle: return .geminiKeyRefused(detail: message)
            default: return .liveFailed(detail: message)
            }
        case .unreachable(let detail):
            // To Google nothing came before this, so it is the network.
            if case .google = target { return .noAnswer(detail: detail) }
            return .noWebSocket(status: nil)
        case .timeout:
            if case .google = target { return .noAnswer(detail: "") }
            return .noWebSocket(status: nil)
        case .dropped(let detail):
            return .liveFailed(detail: detail)
        }
    }

    private final class Holder: @unchecked Sendable { var session: LiveSession? }

    private final class Once: @unchecked Sendable {
        private var continuation: CheckedContinuation<LiveError?, Never>?
        init(_ continuation: CheckedContinuation<LiveError?, Never>) { self.continuation = continuation }
        func finish(_ value: LiveError?) {
            continuation?.resume(returning: value)
            continuation = nil
        }
    }
}
