import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// One WebSocket to Gemini, through LiteLLM. One session carries one dictation.
//
// Audio may be handed over before the connection stands. It is kept and sent
// the moment Gemini is ready, so nobody has to wait for the network before
// speaking.

enum LiveError: Error, Equatable {
    /// LiteLLM refused the key, or does not know the route.
    case refused(status: Int)
    /// The relay or Gemini said no, with a reason.
    case rejected(code: String, message: String)
    /// No connection: wrong address, server down, no network.
    case unreachable(String)
    /// Connected, then cut off.
    case dropped(String)
    /// Connected, but no answer.
    case timeout

    /// Google's free quota is used up, for this minute or for today.
    static let quota = "gemini_quota"

    /// For the log. The system's own words name the server, and the server's
    /// words may hold anything, so neither is written down.
    var forLog: String {
        switch self {
        case .refused(let status): return "refused, status \(status)"
        case .rejected(let code, _): return "rejected, \(code)"
        case .unreachable: return "unreachable"
        case .dropped: return "dropped"
        case .timeout: return "no answer"
        }
    }

    /// Trying again helps against bad networks, not against a wrong key.
    var isWorthRetrying: Bool {
        switch self {
        case .refused(let status): return status >= 500 || status == 429
        case .rejected(let code, _): return code == "gemini_unreachable" || code == Self.quota
        case .unreachable, .dropped, .timeout: return true
        }
    }
}

final class LiveSession: @unchecked Sendable {
    enum Event {
        case ready
        case interim(String)
        case final(String)
        case complete
        case closed(LiveError)
    }

    struct Target {
        var server: ServerAddress
        var key: String
        /// Where the relay answers on the server. See litellm/openwhisper_live.py.
        static let path = "/gemini/openwhisper/live?model=" + GeminiLive.model

        var request: URLRequest {
            var request = URLRequest(url: server.webSocketURL(Self.path))
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            // For a WebSocket this is the longest silence, not the time to
            // connect. That one is watched below.
            request.timeoutInterval = 900
            return request
        }
    }

    /// Reused for every dictation, so TLS can resume instead of starting over.
    private static let network: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 3_600
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration, delegate: NoRedirects.shared, delegateQueue: nil)
    }()

    static let connectTimeout: TimeInterval = 8

    private let queue: DispatchQueue
    private let socket: URLSessionWebSocketTask
    private let setup: String
    private let onEvent: (Event) -> Void

    private var isReady = false
    private var isClosed = false
    private var waiting: [String] = []

    /// Everything runs on `queue`, including `onEvent`.
    init(target: Target, setup: String, queue: DispatchQueue, onEvent: @escaping (Event) -> Void) {
        self.queue = queue
        self.setup = setup
        self.onEvent = onEvent
        socket = Self.network.webSocketTask(with: target.request)
        socket.maximumMessageSize = 4 * 1_024 * 1_024
    }

    func open() {
        socket.resume()
        transmit(setup)
        receive()
        queue.asyncAfter(deadline: .now() + Self.connectTimeout) { [weak self] in
            guard let self, !self.isReady else { return }
            // Through to the server, but no answer from Google behind it.
            let isThrough = (self.socket.response as? HTTPURLResponse)?.statusCode == 101
            self.fail(isThrough ? .rejected(code: "gemini_unreachable", message: "No answer within \(Int(Self.connectTimeout)) s.") : .timeout)
        }
    }

    /// 200 ms per message when catching up, whatever the caller has when live.
    func send(audio: Data) {
        let size = GeminiLive.sampleRate * 2 / 5
        if audio.count <= size {
            post(GeminiLive.audio(audio))
            return
        }
        var start = audio.startIndex
        while start < audio.endIndex {
            let end = min(start + size, audio.endIndex)
            post(GeminiLive.audio(audio.subdata(in: start..<end)))
            start = end
        }
    }

    func endOfSpeech() { post(GeminiLive.activityEnd) }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        waiting = []
        socket.cancel(with: .normalClosure, reason: nil)
    }

    // ------------------------------------------------------------ private

    private func post(_ message: String) {
        guard !isClosed else { return }
        if isReady { transmit(message) } else { waiting.append(message) }
    }

    private func transmit(_ message: String) {
        socket.send(.string(message)) { [weak self] error in
            guard let self, let error else { return }
            // Give the reader a moment: when the server closed with a reason,
            // that reason is better than "could not send".
            self.queue.asyncAfter(deadline: .now() + 0.25) { self.fail(self.describe(error)) }
        }
    }

    private func receive() {
        socket.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard !self.isClosed else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text): self.handle(Data(text.utf8))
                    case .data(let data): self.handle(data)
                    @unknown default: break
                    }
                    if !self.isClosed { self.receive() }
                case .failure(let error):
                    self.fail(self.describe(error))
                }
            }
        }
    }

    private func handle(_ data: Data) {
        for event in GeminiLive.events(in: data) {
            guard !isClosed else { return }
            switch event {
            case .setupComplete:
                guard !isReady else { continue }
                isReady = true
                transmit(GeminiLive.activityStart)
                waiting.forEach(transmit)
                waiting = []
                onEvent(.ready)
            case .interim(let text): onEvent(.interim(text))
            case .final(let text): onEvent(.final(text))
            case .complete: onEvent(.complete)
            // Only a warning. The close that follows is what counts.
            case .goAway: break
            case .failure(let code, let message): fail(.rejected(code: code, message: message))
            }
        }
    }

    private func fail(_ error: LiveError) {
        guard !isClosed else { return }
        isClosed = true
        waiting = []
        socket.cancel(with: .goingAway, reason: nil)
        onEvent(.closed(error))
    }

    private func describe(_ error: Error) -> LiveError {
        if let status = (socket.response as? HTTPURLResponse)?.statusCode, status != 101, status >= 300 {
            return .refused(status: status)
        }
        let code = socket.closeCode
        let reason = socket.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? ""
        switch code {
        case .policyViolation, .invalidFramePayloadData, .unsupportedData:
            return .rejected(code: "gemini_refused", message: reason.isEmpty ? "Close code \(code.rawValue)" : reason)
        default: break
        }
        let text = reason.isEmpty ? error.localizedDescription : reason
        return isReady ? .dropped(text) : .unreachable(text)
    }
}

/// A redirect would take the key along to an address nobody has entered, or
/// carry it unencrypted. So none is followed. The check reports them.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    static let shared = NoRedirects()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
