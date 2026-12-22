import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Tests the whole way from this Mac to Gemini, one step after the other.
//
// "It does not work" has five different causes with five different cures.
// The check walks along the way and stops at the first step that fails, so
// the page can say what to do about exactly that one.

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
    /// Something answers, but it is not LiteLLM.
    case notLiteLLM(status: Int)
    case keyRefused
    case relayMissing
    case relayOutdated
    case geminiKeyMissing
    case geminiKeyRefused(detail: String)
    case geminiUnreachable(detail: String)
    /// Plain requests pass, the WebSocket does not: a reverse proxy.
    case noWebSocket(status: Int?)
    case liveFailed(detail: String)
    case serverError(status: Int)

    var step: ConnectionStep {
        switch self {
        case .badAddress, .noAnswer, .hostNotFound, .certificate, .notLiteLLM, .serverError: return .server
        case .keyRefused: return .key
        case .relayMissing, .relayOutdated: return .relay
        case .geminiKeyMissing, .geminiKeyRefused, .geminiUnreachable: return .gemini
        case .noWebSocket, .liveFailed: return .live
        }
    }
}

enum ConnectionCheck {
    static let healthPath = "/gemini/openwhisper/health"
    /// The version of litellm/openwhisper_live.py this app needs.
    static let relayVersion = 1

    enum Result: Equatable {
        case success(milliseconds: Int)
        case failure(ConnectionProblem)
    }

    /// `reached` is called on the way, once for every step that is fine.
    static func run(address: String, key: String, reached: @escaping @Sendable (ConnectionStep) -> Void) async -> Result {
        guard let server = ServerAddress(address) else { return .failure(.badAddress) }
        do {
            try await checkRelay(server: server, key: key, reached: reached)
            let time = try await checkLive(server: server, key: key)
            reached(.gemini)
            reached(.live)
            return .success(milliseconds: time)
        } catch let problem as Problem {
            return .failure(problem.what)
        } catch {
            return .failure(.liveFailed(detail: error.localizedDescription))
        }
    }

    private struct Problem: Error { let what: ConnectionProblem }

    // ------------------------------------------------------------ over HTTP

    private static func checkRelay(server: ServerAddress, key: String,
                                   reached: @Sendable (ConnectionStep) -> Void) async throws {
        let (status, body) = try await get(server.url(healthPath), key: key)
        let answer = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]

        if status == 200, answer?["service"] as? String == "openwhisper-live" {
            reached(.server)
            reached(.key)
            guard answer?["version"] as? Int ?? 0 >= relayVersion else { throw Problem(what: .relayOutdated) }
            reached(.relay)
            guard answer?["gemini_key"] as? Bool == true else { throw Problem(what: .geminiKeyMissing) }
            return
        }

        // Not the answer we hoped for. This address answers on every
        // LiteLLM, without a key, and tells the cases apart.
        let (alive, _) = try await get(server.url("/health/liveliness"), key: nil)
        guard alive == 200 else {
            if status >= 500 { throw Problem(what: .serverError(status: status)) }
            throw Problem(what: .notLiteLLM(status: status))
        }
        reached(.server)

        // Is it the key, or the route? The model list needs only the key.
        let (models, _) = try await get(server.url("/v1/models"), key: key)
        if models == 401 || models == 403 || (models == 400 && (status == 401 || status == 400)) {
            throw Problem(what: .keyRefused)
        }
        reached(.key)
        throw Problem(what: .relayMissing)
    }

    private static let network: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }()

    private static func get(_ url: URL, key: String?) async throws -> (Int, Data) {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await network.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch {
            throw Problem(what: describe(error))
        }
    }

    static func describe(_ error: Error) -> ConnectionProblem {
        guard let error = error as? URLError else { return .noAnswer(detail: error.localizedDescription) }
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed: return .hostNotFound
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot: return .certificate
        default: return .noAnswer(detail: error.localizedDescription)
        }
    }

    // ------------------------------------------------------------ live

    /// Opens a real session and waits until Gemini is ready to listen.
    /// Returns how long that took, in milliseconds.
    private static func checkLive(server: ServerAddress, key: String) async throws -> Int {
        let queue = DispatchQueue(label: "openwhisper.check")
        let started = DispatchTime.now()
        let holder = Holder()
        let failure: LiveError? = await withCheckedContinuation { continuation in
            queue.async {
                let once = Once(continuation)
                let session = LiveSession(
                    target: .init(server: server, key: key),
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
        throw Problem(what: problem(from: failure))
    }

    private static func problem(from error: LiveError) -> ConnectionProblem {
        switch error {
        // The key was fine a moment ago, so this is about the model.
        case .refused(let status) where status == 401 || status == 403:
            return .keyRefused
        case .refused(let status):
            return .noWebSocket(status: status)
        case .rejected(let code, let message):
            switch code {
            case "gemini_key_missing": return .geminiKeyMissing
            case "gemini_unreachable": return .geminiUnreachable(detail: message)
            case "gemini_refused": return .geminiKeyRefused(detail: message)
            default: return .liveFailed(detail: message)
            }
        case .unreachable, .timeout:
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
