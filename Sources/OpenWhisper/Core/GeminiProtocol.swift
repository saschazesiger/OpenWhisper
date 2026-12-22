import Foundation

// The messages of the Gemini Live API, as far as dictation needs them.
//
// One dictation is one turn. The app says when speech begins and when it
// ends (`activityStart`, `activityEnd`), because it knows exactly: that is
// when the key goes down and up. Google's own pause detection stays off. It
// splits a dictation at every breath, and text has been lost at the seams.

enum GeminiLive {
    static let model = "gemini-transcribe-live-1"
    static let sampleRate = 16_000
    /// Google accepts ten minutes per connection. The app stops earlier.
    static let longestTake: TimeInterval = 9.5 * 60

    enum Mode: String {
        /// Fillers, repetitions and corrected slips are removed, lists and
        /// numbers are formatted.
        case smart = "SMART"
        /// Every word as spoken.
        case verbatim = "VERBATIM"
    }

    // ------------------------------------------------------------ to Gemini

    static func setup(mode: Mode, languages: [String], vocabulary: [String]) -> String {
        var transcription: [String: Any] = ["mode": mode.rawValue]
        if !languages.isEmpty { transcription["languageCodes"] = languages }
        if !vocabulary.isEmpty { transcription["customVocabulary"] = Array(vocabulary.prefix(1_000)) }
        let message: [String: Any] = ["setup": [
            "model": "models/\(model)",
            "generationConfig": ["responseModalities": ["TEXT"]],
            "inputAudioTranscription": transcription,
            "realtimeInputConfig": ["automaticActivityDetection": ["disabled": true]],
        ] as [String: Any]]
        let data = (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static let activityStart = #"{"realtimeInput":{"activityStart":{}}}"#
    static let activityEnd = #"{"realtimeInput":{"activityEnd":{}}}"#

    /// Written by hand: this runs 25 times a second while someone speaks.
    static func audio(_ pcm: Data) -> String {
        "{\"realtimeInput\":{\"audio\":{\"data\":\"" + pcm.base64EncodedString()
            + "\",\"mimeType\":\"audio/pcm;rate=16000\"}}}"
    }

    // ------------------------------------------------------------ from Gemini

    enum Event: Equatable {
        case setupComplete
        case interim(String)
        case final(String)
        case complete
        case goAway
        case failure(code: String, message: String)
    }

    /// One message can carry several events. Text comes before completion,
    /// so a message with both is never mistaken for an empty answer.
    static func events(in data: Data) -> [Event] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        var events: [Event] = []

        if let error = root["error"] as? [String: Any] {
            let code = (error["code"] as? String) ?? (error["status"] as? String)
                ?? (error["code"] as? Int).map(String.init) ?? "unknown"
            events.append(.failure(code: code, message: error["message"] as? String ?? code))
        }
        if root["setupComplete"] != nil { events.append(.setupComplete) }
        if let content = root["serverContent"] as? [String: Any] {
            if let interim = content["interimInputTranscription"] as? [String: Any],
               let text = interim["text"] as? String {
                events.append(.interim(text))
            }
            // A missing text is meaningful: it is how an empty result looks.
            if let final = content["inputTranscription"] as? [String: Any] {
                events.append(.final(final["text"] as? String ?? ""))
            }
            if content["generationComplete"] as? Bool == true || content["turnComplete"] as? Bool == true {
                events.append(.complete)
            }
        }
        if root["goAway"] != nil { events.append(.goAway) }
        return events
    }
}

/// Collects what arrives during one turn.
struct TurnText {
    let mode: GeminiLive.Mode
    /// The finished text. SMART sends the whole text every time, so it
    /// replaces; VERBATIM sends the next piece, so it is added.
    private(set) var finished = ""
    /// Everything heard, word for word, including what SMART removed later.
    private(set) var heard = ""
    private(set) var hasFinal = false

    private var earlier = ""      // heard in segments that are already closed
    private var interim = ""

    init(mode: GeminiLive.Mode) { self.mode = mode }

    var preview: String { Self.join(finished, interim) }

    mutating func apply(interim text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // Interim text normally repeats the whole turn. Should the server
        // ever start over in the middle, the earlier part must not vanish.
        let before = Words.keys(interim)
        let after = Words.keys(text)
        if before.count >= 6, after.count * 2 < before.count, before.first != after.first {
            earlier = Self.join(earlier, interim)
            if !hasFinal { finished = "" }
        }
        interim = text
        heard = Self.join(earlier, interim)
    }

    mutating func apply(final text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Some messages carry only metadata. They must not wipe a text that
        // has already arrived.
        if text.isEmpty, !finished.isEmpty { return }
        switch mode {
        case .smart:
            finished = text
        case .verbatim:
            finished = text.hasPrefix(finished) ? text : Self.join(finished, text)
        }
        hasFinal = true
        earlier = heard
        interim = ""
    }

    static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }
}
