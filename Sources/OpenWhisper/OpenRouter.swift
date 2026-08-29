import Foundation

// The OpenRouter side of the app.
//
// OpenRouter has no dedicated speech endpoint. Transcription goes through
// the normal chat completions API with an `input_audio` part, which is why
// only models that accept audio can be picked in the settings — the list is
// filtered on exactly that flag, straight from the API, so it stays correct
// as models come and go.

private let base = "https://openrouter.ai/api/v1"

// ---------------------------------------------------------------- Model

struct ORModel: Identifiable, Hashable {
    let id: String
    let name: String
    let summary: String
    let contextLength: Int
    let audioPrice: Double        // dollars per audio input token
    let promptPrice: Double
    let completionPrice: Double
    /// Can be used for dictation. The rest are still listed, because the
    /// second pass only needs to read text.
    let acceptsAudio: Bool

    /// Roughly a minute of dictation. Audio tokenises at about 32 tokens per
    /// second across the providers that take audio, and a minute of speech
    /// comes back as a couple of hundred output tokens. Labelled as an
    /// estimate everywhere it is shown; the history stores what was really
    /// billed.
    var costPerMinute: Double { audioPrice * 1_920 + completionPrice * 250 }

    var vendor: String { id.split(separator: "/").first.map(String.init) ?? "" }

    /// OpenRouter lists a handful of models at no charge. Worth saying so
    /// plainly rather than showing "$0".
    var isFree: Bool { audioPrice == 0 && promptPrice == 0 && completionPrice == 0 }

    /// Roughly what one rewrite costs: a transcript in, a transcript out,
    /// a few hundred tokens each way.
    var costPerRewrite: Double { promptPrice * 400 + completionPrice * 300 }

    /// Models people reach for first for dictation. A hint, not a default:
    /// nothing is ever picked for the user.
    var isCommonChoice: Bool {
        id.hasPrefix("google/gemini") && id.contains("flash")
            || id.hasPrefix("openai/gpt-audio")
            || id.contains("voxtral")
    }

    /// The same hint for the second pass, where the job is small and the
    /// small models do it well.
    var isCommonRewriteChoice: Bool {
        let small = ["flash", "mini", "haiku", "lite", "small"].contains { id.contains($0) }
        return small && completionPrice > 0 && completionPrice <= 0.000002
    }
}

// ---------------------------------------------------------------- Results

struct Transcription {
    var text: String
    var cost: Double?
    var audioTokens: Int?
    var outputTokens: Int?
}

struct KeyInfo {
    var label: String
    var usage: Double
    var limit: Double?
    var isFreeTier: Bool

    var remaining: Double? { limit.map { max(0, $0 - usage) } }
}

enum OpenRouterError: LocalizedError {
    case noKey
    case noModel
    case http(Int, String)
    case network(String)
    case emptyAnswer
    case badResponse

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "No API key yet. Add one in Settings."
        case .noModel:
            return "No model picked yet. Choose one in Settings."
        case .emptyAnswer:
            return "The model returned no text. If this keeps happening, try another model."
        case .badResponse:
            return "OpenRouter sent something this app could not read."
        case .network(let why):
            return "Could not reach OpenRouter: \(why)"
        case .http(let code, let message):
            switch code {
            case 401: return "OpenRouter rejected the API key. Check it in Settings."
            case 402: return "Your OpenRouter account is out of credit. Top it up at openrouter.ai/credits."
            case 403: return "The request was blocked: \(message)"
            case 404: return "That model is not available any more. Pick a different one in Settings."
            case 408: return "The request timed out. Try a shorter recording."
            case 429: return "Too many requests in a row. Wait a moment and try again."
            case 500...599: return "OpenRouter or the model provider had a problem (\(code)). Try again."
            default: return message.isEmpty ? "OpenRouter returned error \(code)." : message
            }
        }
    }
}

// ---------------------------------------------------------------- Client

enum OpenRouter {
    private static func request(_ path: String, key: String?, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: base + path)!)
        request.timeoutInterval = timeout
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        // OpenRouter shows these on the activity page, so a user can tell
        // which app spent what.
        request.setValue("https://github.com/saschazesiger/OpenWhisper", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("OpenWhisper", forHTTPHeaderField: "X-Title")
        return request
    }

    private static func send(_ request: URLRequest) async throws -> [String: Any] {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw OpenRouterError.network(error.localizedDescription)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OpenRouterError.badResponse
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Some failures arrive as HTTP 200 with an error object inside.
        if let error = json["error"] as? [String: Any] {
            let message = error["message"] as? String ?? ""
            let code = error["code"] as? Int ?? status
            throw OpenRouterError.http(code, message)
        }
        guard (200..<300).contains(status) else {
            throw OpenRouterError.http(status, "")
        }
        return json
    }

    // ------------------------------------------------------------ models

    /// Every model that gives text back — flagged with whether it can also
    /// listen. One request serves both pickers. No key needed.
    static func models() async throws -> [ORModel] {
        let json = try await send(request("/models", key: nil, timeout: 20))
        guard let list = json["data"] as? [[String: Any]] else { throw OpenRouterError.badResponse }

        var models: [ORModel] = []
        for entry in list {
            guard let id = entry["id"] as? String else { continue }
            let architecture = entry["architecture"] as? [String: Any] ?? [:]
            let inputs = architecture["input_modalities"] as? [String] ?? ["text"]
            let outputs = architecture["output_modalities"] as? [String] ?? ["text"]
            guard outputs.contains("text"), inputs.contains("text") || inputs.contains("audio")
            else { continue }

            // Batch variants answer hours later, and the auto router may
            // pick a model that cannot hear. Neither belongs in a
            // push-to-talk app.
            guard !id.hasSuffix(":batch"), !id.hasPrefix("openrouter/auto") else { continue }

            let pricing = entry["pricing"] as? [String: Any] ?? [:]
            func price(_ keys: [String]) -> Double {
                for key in keys {
                    if let string = pricing[key] as? String, let value = Double(string) { return value }
                    if let value = pricing[key] as? Double { return value }
                }
                return 0
            }
            let prompt = price(["prompt"])
            guard prompt >= 0 else { continue }   // -1 means "variable", i.e. a router

            models.append(ORModel(
                id: id,
                name: entry["name"] as? String ?? id,
                summary: (entry["description"] as? String ?? "")
                    .replacingOccurrences(of: "\n", with: " "),
                contextLength: entry["context_length"] as? Int ?? 0,
                audioPrice: price(["input_audio_tokens", "audio", "input_audio"]),
                promptPrice: prompt,
                completionPrice: price(["completion"]),
                acceptsAudio: inputs.contains("audio")))
        }
        return models
    }

    // ------------------------------------------------------------ key

    static func keyInfo(key: String) async throws -> KeyInfo {
        guard !key.isEmpty else { throw OpenRouterError.noKey }
        let json = try await send(request("/key", key: key, timeout: 20))
        guard let data = json["data"] as? [String: Any] else { throw OpenRouterError.badResponse }
        return KeyInfo(
            label: data["label"] as? String ?? "OpenRouter key",
            usage: data["usage"] as? Double ?? 0,
            limit: data["limit"] as? Double,
            isFreeTier: data["is_free_tier"] as? Bool ?? false)
    }

    // ------------------------------------------------------------ transcribe

    static func transcribe(wav: Data, model: String, key: String,
                           systemPrompt: String) async throws -> Transcription {
        guard !key.isEmpty else { throw OpenRouterError.noKey }
        guard !model.isEmpty else { throw OpenRouterError.noModel }

        var request = request("/chat/completions", key: key, timeout: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": [
                    ["type": "text", "text": "Transcribe this recording."],
                    ["type": "input_audio",
                     "input_audio": ["data": wav.base64EncodedString(), "format": "wav"]],
                ]],
            ],
            // Dictation has one right answer; creativity is not wanted.
            "temperature": 0,
            // Asks OpenRouter to bill-stamp the reply, so the history can
            // show what a transcript really cost instead of an estimate.
            "usage": ["include": true],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let json = try await send(request)
        guard let choices = json["choices"] as? [[String: Any]], let first = choices.first,
              let message = first["message"] as? [String: Any]
        else { throw OpenRouterError.badResponse }

        var text = ""
        if let string = message["content"] as? String {
            text = string
        } else if let parts = message["content"] as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined()
        }
        text = clean(text)
        guard !text.isEmpty else { throw OpenRouterError.emptyAnswer }

        let usage = json["usage"] as? [String: Any]
        let details = usage?["prompt_tokens_details"] as? [String: Any]
        return Transcription(
            text: text,
            cost: usage?["cost"] as? Double,
            audioTokens: details?["audio_tokens"] as? Int ?? usage?["prompt_tokens"] as? Int,
            outputTokens: usage?["completion_tokens"] as? Int)
    }

    // ------------------------------------------------------------ rewrite

    /// The second pass: text in, edited text out. Same endpoint, no audio,
    /// and the same billing stamp so the history can add both halves up.
    static func rewrite(text: String, model: String, key: String,
                        instruction: String) async throws -> Transcription {
        guard !key.isEmpty else { throw OpenRouterError.noKey }
        guard !model.isEmpty else { throw OpenRouterError.noModel }

        var request = request("/chat/completions", key: key, timeout: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": Rewrite.systemPrompt(for: instruction)],
                ["role": "user", "content": text],
            ],
            "temperature": 0,
            "usage": ["include": true],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let json = try await send(request)
        guard let choices = json["choices"] as? [[String: Any]], let first = choices.first,
              let message = first["message"] as? [String: Any]
        else { throw OpenRouterError.badResponse }

        var edited = ""
        if let string = message["content"] as? String {
            edited = string
        } else if let parts = message["content"] as? [[String: Any]] {
            edited = parts.compactMap { $0["text"] as? String }.joined()
        }
        edited = clean(edited)
        guard !edited.isEmpty else { throw OpenRouterError.emptyAnswer }

        let usage = json["usage"] as? [String: Any]
        return Transcription(
            text: edited,
            cost: usage?["cost"] as? Double,
            audioTokens: usage?["prompt_tokens"] as? Int,
            outputTokens: usage?["completion_tokens"] as? Int)
    }

    /// Models sometimes dress the transcript up even when told not to. This
    /// strips the usual wrappers so the clipboard holds plain text.
    static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if text.hasPrefix("```") {
            var lines = text.components(separatedBy: "\n")
            lines.removeFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true {
                lines.removeLast()
            }
            text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        for prefix in ["Transcript:", "Transcription:", "Here is the transcript:",
                       "Here's the transcript:"] {
            if text.lowercased().hasPrefix(prefix.lowercased()) {
                text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // A whole answer wrapped in quotes is the model quoting, not the
        // speaker. A quote inside the text is left alone.
        if text.count > 1, text.hasPrefix("\""), text.hasSuffix("\""),
           !text.dropFirst().dropLast().contains("\"") {
            text = String(text.dropFirst().dropLast())
        }

        return text
    }
}
