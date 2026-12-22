import Foundation

// One dictation, from the first sample to the finished text.
//
// The promise of this file: whatever was said is never lost. The complete
// recording stays in memory until a text exists, so every failure has the
// same cure. A fresh connection gets the whole recording again, much faster
// than it was spoken, and the user keeps talking meanwhile.

final class Utterance: @unchecked Sendable {
    struct Settings {
        var target: LiveSession.Target
        var mode: GeminiLive.Mode
        var languages: [String]
        var vocabulary: [String]
    }

    struct Outcome: Equatable {
        /// What gets inserted. Empty if nobody spoke.
        var text: String
        /// Word for word, as heard while speaking.
        var heard: String
        /// Set when the cleaned text could not be trusted and the wording
        /// was kept instead.
        var doubt: Plausibility.Doubt?
    }

    enum Link: Equatable { case connecting, live, interrupted }

    /// Called on an internal queue.
    var onPreview: ((String) -> Void)?
    var onLink: ((Link) -> Void)?
    /// A mistake that no retry can fix. The recording is still available.
    var onFatal: ((LiveError) -> Void)?

    private let settings: Settings
    private let queue = DispatchQueue(label: "openwhisper.utterance", qos: .userInitiated)

    // All of this is only touched on `queue`.
    private var recording = Data()
    private var session: LiveSession?
    private var generation = 0
    private var text: TurnText
    private var mode: GeminiLive.Mode
    private var shownWords = 0
    private var failures = 0
    private var link: Link = .connecting
    private var isOver = false
    /// Set when no retry can help. The recording goes on regardless: a wrong
    /// key is no reason to lose what is being said right now.
    private var hopeless: LiveError?

    private var isFinishing = false
    private var isComplete = false
    private var lastSign = DispatchTime.now()
    private var started = DispatchTime.now()
    private var settling: DispatchWorkItem?
    private var answer: CheckedContinuation<Outcome, Error>?
    /// The first, complete pass whose result was in doubt.
    private var doubted: (doubt: Plausibility.Doubt, heard: String)?

    init(_ settings: Settings) {
        self.settings = settings
        mode = settings.mode
        text = TurnText(mode: settings.mode)
    }

    // ------------------------------------------------------------ control

    func start() { queue.async { self.connect() } }

    func append(_ pcm: Data) {
        queue.async {
            guard !self.isOver, !self.isFinishing else { return }
            self.recording.append(pcm)
            self.session?.send(audio: pcm)
        }
    }

    /// The key is up. Returns the text, or throws once every attempt failed.
    func finish() async throws -> Outcome {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard !self.isOver else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let hopeless = self.hopeless {
                    self.end()
                    continuation.resume(throwing: hopeless)
                    return
                }
                self.answer = continuation
                self.isFinishing = true
                self.isComplete = false
                self.failures = 0
                self.started = .now()
                self.lastSign = .now()
                if let session = self.session {
                    session.endOfSpeech()
                } else {
                    // Between two attempts. Do not wait out the pause.
                    self.connect()
                }
                self.watch()
            }
        }
    }

    func cancel() {
        queue.async {
            guard !self.isOver else { return }
            self.end()
            self.answer?.resume(throwing: CancellationError())
            self.answer = nil
        }
    }

    /// 16 kHz, 16 bit, mono. Kept until the utterance is released.
    var pcm: Data { queue.sync { recording } }

    // ------------------------------------------------------------ connection

    private func connect() {
        guard !isOver else { return }
        generation += 1
        let current = generation
        session?.close()
        text = TurnText(mode: mode)
        isComplete = false
        settling?.cancel()
        lastSign = .now()

        let session = LiveSession(
            target: settings.target,
            setup: GeminiLive.setup(mode: mode, languages: settings.languages,
                                    vocabulary: settings.vocabulary),
            queue: queue
        ) { [weak self] event in
            guard let self, self.generation == current, !self.isOver else { return }
            self.handle(event)
        }
        self.session = session
        session.open()
        if !recording.isEmpty { session.send(audio: recording) }
        if isFinishing { session.endOfSpeech() }
    }

    private func handle(_ event: LiveSession.Event) {
        lastSign = .now()
        switch event {
        case .ready:
            set(link: .live)
        case .interim(let words):
            failures = isFinishing ? failures : 0
            text.apply(interim: words)
            show()
        case .final(let words):
            text.apply(final: words)
            show()
            judge()
        case .complete:
            isComplete = true
            judge()
        case .closed(let error):
            session = nil
            recover(from: error)
        }
    }

    /// While a new connection catches up, the card keeps the text it had
    /// instead of starting again from the first word.
    private func show() {
        let preview = text.preview
        let count = Words.count(preview)
        guard !isFinishing || text.hasFinal || count >= shownWords else { return }
        guard text.hasFinal || Double(count) >= Double(shownWords) * 0.7 else { return }
        // A result that is about to be checked must not flash up first.
        if text.hasFinal, isFinishing, mode == .smart,
           Plausibility.doubt(heard: text.heard, cleaned: text.finished) != nil { return }
        shownWords = count
        onPreview?(preview)
    }

    private func set(link new: Link) {
        guard link != new else { return }
        link = new
        onLink?(new)
    }

    private func recover(from error: LiveError) {
        // A result that is complete does not need its connection any more.
        if isFinishing, text.hasFinal, !text.finished.isEmpty {
            settle()
            return
        }
        guard error.isWorthRetrying else {
            conclude(with: error)
            return
        }
        failures += 1
        set(link: .interrupted)
        if isFinishing, failures > 2 {
            conclude(with: error)
            return
        }
        let pause = isFinishing ? 0.2 * Double(failures) : min(3, 0.3 * pow(2, Double(failures - 1)))
        let current = generation
        queue.asyncAfter(deadline: .now() + pause) { [weak self] in
            guard let self, self.generation == current, self.session == nil else { return }
            self.connect()
        }
    }

    /// No way forward with this attempt.
    private func conclude(with error: LiveError) {
        if let doubted {
            // The second pass was only a check. The first one heard it all.
            deliver(Outcome(text: tidied(doubted.heard), heard: doubted.heard,
                            doubt: doubted.doubt))
            return
        }
        if let answer {
            end()
            self.answer = nil
            answer.resume(throwing: error)
        } else {
            hopeless = error
            generation += 1
            session?.close()
            session = nil
            onFatal?(error)
        }
    }

    // ------------------------------------------------------------ result

    /// Text and completion arrive in no guaranteed order. Both together mean
    /// done. One alone gets a short moment for the other to follow.
    private func judge() {
        guard isFinishing else { return }
        settling?.cancel()
        if text.hasFinal, isComplete, !text.finished.isEmpty { settle(); return }
        guard text.hasFinal || isComplete else { return }
        let work = DispatchWorkItem { [weak self] in self?.settle() }
        settling = work
        queue.asyncAfter(deadline: .now() + (text.hasFinal && !text.finished.isEmpty ? 0.25 : 0.45),
                         execute: work)
    }

    private func settle() {
        guard isFinishing, !isOver else { return }
        settling?.cancel()

        if mode == .smart {
            guard let doubt = Plausibility.doubt(heard: text.heard, cleaned: text.finished) else {
                deliver(Outcome(text: text.finished, heard: text.heard, doubt: nil))
                return
            }
            // Something is missing. Ask again, this time for every word.
            doubted = (doubt, text.heard)
            mode = .verbatim
            failures = 0
            started = .now()
            connect()
            return
        }

        let heard = doubted?.heard ?? text.heard
        var words = tidied(text.finished)
        // Even the word-for-word pass can fall short of what was heard live.
        // Smaller differences are for the better: this pass heard it all in
        // one piece.
        if let doubt = Plausibility.doubt(heard: heard, cleaned: words), doubt != .obeyed {
            words = tidied(heard)
        }
        if settings.mode == .verbatim, !text.finished.isEmpty, words == tidied(text.finished) {
            // The user asked for every word, fillers included.
            words = text.finished
        }
        deliver(Outcome(text: words, heard: heard, doubt: doubted?.doubt))
    }

    private func tidied(_ text: String) -> String {
        Tidy.fillersRemoved(text, english: settings.languages.first?.hasPrefix("en") == true)
    }

    private func deliver(_ outcome: Outcome) {
        end()
        // Up to 19 MB. Without a text the caller may want to keep it.
        if !outcome.text.isEmpty { recording = Data() }
        answer?.resume(returning: outcome)
        answer = nil
    }

    private func end() {
        isOver = true
        settling?.cancel()
        generation += 1
        session?.close()
        session = nil
        onPreview = nil
        onLink = nil
        onFatal = nil
    }

    /// Seconds recorded so far.
    var seconds: Double { queue.sync { Double(recording.count) / Double(GeminiLive.sampleRate * 2) } }

    /// After the key is up, silence from the server is a failure.
    private func watch() {
        let current = started
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.isFinishing, !self.isOver else { return }
            let seconds = Double(self.recording.count) / Double(GeminiLive.sampleRate * 2)
            // A long recording that is sent again takes a while to be heard.
            let again = self.failures > 0 || self.doubted != nil
            let patience = self.link != .live ? LiveSession.connectTimeout + 1
                : 4 + seconds * (again ? 0.15 : 0.02)
            let silent = Double(DispatchTime.now().uptimeNanoseconds - self.lastSign.uptimeNanoseconds) / 1e9
            let total = Double(DispatchTime.now().uptimeNanoseconds - current.uptimeNanoseconds) / 1e9
            if total > 25 + seconds * 0.5 {
                self.session?.close()
                self.session = nil
                self.conclude(with: .timeout)
                return
            }
            if silent > patience, self.session != nil {
                self.session?.close()
                self.session = nil
                self.recover(from: .timeout)
            }
            self.watch()
        }
    }
}
