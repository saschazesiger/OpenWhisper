import AppKit
import AVFoundation
import Combine

// The whole flow in one place: key down, listen, key up, insert, remember.
// Everything else either feeds this or displays it.

@MainActor
final class Dictation: ObservableObject {
    static let shared = Dictation()

    enum Phase: Equatable {
        case idle
        case listening(handsFree: Bool)
        case finishing
        case done(Receipt)
        case failed(Failure)

        var isListening: Bool { if case .listening = self { return true }; return false }
        var isBusy: Bool { isListening || self == .finishing }
    }

    struct Receipt: Equatable {
        var words: Int
        var app: String?
        var result: Inserter.Result
    }

    enum Failure: Equatable {
        case notSetUp
        case microphoneNotAllowed
        case microphoneAsked
        case noMicrophone
        case microphoneFailed(String)
        case microphoneMuted
        case nothingHeard
        case tooShort
        case keyRefused
        case relayMissing
        case offline
        case gemini(String)
        case server(Int)

        /// Nothing went wrong. A few words on the bar are enough.
        var isHint: Bool { self == .nothingHeard || self == .tooShort }

        /// Worth sending again without saying it again.
        var canRetry: Bool {
            switch self {
            case .keyRefused, .relayMissing, .offline, .gemini, .server: return true
            default: return false
            }
        }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var link = Utterance.Link.connecting
    @Published private(set) var lastText = ""
    /// When the current dictation began. The clock on the card reads it.
    @Published private(set) var startedAt = Date()
    /// Recordings that are being sent again from the history page.
    @Published private(set) var resending: Set<String> = []

    let live = LiveText()

    /// One dictation on its way from the microphone to the text field.
    private final class Take {
        let utterance: Utterance
        let began = Date()
        var length: TimeInterval = 0
        var isRevealed = false
        var handsFree: Bool
        var lastVoice = Date()
        init(_ utterance: Utterance, handsFree: Bool) { self.utterance = utterance; self.handsFree = handsFree }
    }

    private let recorder = Recorder.shared
    private var listener: KeyListener { HotkeyMonitor.shared.listener }
    /// The one being spoken, or the last one, until its result is shown.
    private var current: Take?
    private var clock: Timer?
    private var rest: DispatchWorkItem?
    /// Texts are inserted in the order they were spoken, even when a second
    /// dictation starts before the first one has arrived.
    private var line: Task<Void, Never>?
    private var failedTake: UnsentTake?

    private init() { if Demo.isOn { lastText = Demo.lastText } }

    func attach() {
        listener.onAction = { [weak self] in self?.perform($0) }
        HotkeyMonitor.shared.start()
        Sounds.prepare()
        recorder.prepare(microphone: Preferences.shared.microphone)

        // The lid closes, the screen locks: what was said until then counts.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.phase.isListening else { return }
                    self.listener.reset()
                    self.finish()
                }
            }
        }
    }

    private func perform(_ action: KeyGesture.Action) {
        switch action {
        case .none: break
        case .start:
            let hotkey = Preferences.shared.hotkey
            begin(handsFree: false, quietly: hotkey.kind == .modifier && hotkey.modifier?.isBusyKey == true)
        case .lock: goHandsFree()
        case .finish: finish()
        case .wait:
            DispatchQueue.main.asyncAfter(deadline: .now() + KeyGesture.doubleTap) { [listener] in listener.expire() }
        case .tooShort:
            let wasVisible = current?.isRevealed == true
            drop()
            if wasVisible { fail(.tooShort) }
        case .discard, .cancel: drop()
        }
    }

    // ------------------------------------------------------------ start

    /// Click on the bar, or the menu.
    func toggle() {
        if phase.isListening {
            listener.reset()
            finish()
        } else {
            listener.lockFromOutside()
            begin(handsFree: true, quietly: false)
        }
    }

    private func begin(handsFree: Bool, quietly: Bool) {
        rest?.cancel()
        let preferences = Preferences.shared
        guard let target = preferences.target else {
            fail(.notSetUp)
            return
        }
        switch Permissions.microphone {
        case .authorized: break
        case .notDetermined:
            // The question would swallow the sentence. Ask now, dictate next.
            fail(.microphoneAsked)
            Task { if await Permissions.requestMicrophone() { self.dismiss() } }
            return
        default:
            fail(.microphoneNotAllowed)
            return
        }

        let utterance = Utterance(.init(
            target: target, mode: preferences.verbatim ? .verbatim : .smart,
            languages: preferences.language.id.isEmpty ? [] : [preferences.language.id],
            vocabulary: preferences.vocabulary))
        let take = Take(utterance, handsFree: handsFree)
        current = take
        failedTake = nil
        link = .connecting
        live.reset()

        let verbatim = preferences.verbatim
        utterance.onPreview = { [weak self] text in
            let shown = verbatim ? text : Tidy.preview(text)
            DispatchQueue.main.async {
                guard let self, self.current === take, self.phase != .idle || !take.isRevealed else { return }
                self.live.show(shown)
            }
        }
        utterance.onLink = { [weak self] link in
            DispatchQueue.main.async { if self?.current === take { self?.link = link } }
        }
        utterance.onFatal = { [weak self] error in
            Log.write("connection: \(error)")
            DispatchQueue.main.async { if self?.current === take { self?.link = .interrupted } }
        }
        utterance.start()
        recorder.start(microphone: preferences.microphone, onAudio: { utterance.append($0) }, onFailure: { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.current === take else { return }
                take.utterance.cancel()
                self.listener.reset()
                Log.write("microphone failed: \(error)")
                switch error {
                case .noMicrophone: self.fail(.noMicrophone)
                case .failed(let detail): self.fail(.microphoneFailed(detail))
                }
            }
        })

        if quietly {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.current === take else { return }
                self.reveal(take)
            }
        } else {
            reveal(take)
        }
    }

    private func reveal(_ take: Take) {
        guard !take.isRevealed else { return }
        take.isRevealed = true
        startedAt = take.began
        phase = .listening(handsFree: take.handsFree)
        Sounds.start()
        // After the views have been built, so this is what the eye sees.
        DispatchQueue.main.async {
            Log.write(String(format: "bar shown after %.0f ms", Date().timeIntervalSince(take.began) * 1_000))
        }
        clock?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchOver(take) }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    private func goHandsFree() {
        guard let take = current else { return }
        take.handsFree = true
        take.isRevealed ? (phase = .listening(handsFree: true)) : reveal(take)
    }

    /// Ends what nobody ends: the ten-minute limit of Gemini, and a
    /// hands-free dictation somebody walked away from.
    private func watchOver(_ take: Take) {
        guard current === take, phase.isListening else { return }
        let now = Date()
        if recorder.meter.level > 0.2 { take.lastVoice = now }
        let tooLong = now.timeIntervalSince(take.began) > GeminiLive.longestTake
        let forgotten = take.handsFree && now.timeIntervalSince(take.lastVoice) > 120
        if tooLong || forgotten {
            Log.write(tooLong ? "stopped at the time limit" : "stopped after two minutes of silence")
            listener.reset()
            finish()
        }
    }

    // ------------------------------------------------------------ stop

    /// Nothing was meant, or it was cancelled. Leaves no trace.
    private func drop() {
        guard let take = current, phase.isListening || !take.isRevealed else { return }
        current = nil
        stopClock()
        recorder.cancel()
        take.utterance.cancel()
        settle(.idle)
    }

    /// The cross on the bar.
    func cancel() {
        listener.reset()
        if phase == .finishing, let take = current {
            current = nil
            take.utterance.cancel()
            settle(.idle)
        } else {
            drop()
        }
    }

    func keyWasReconfigured() { if phase.isListening { cancel() } }

    private func stopClock() { clock?.invalidate(); clock = nil }

    private func finish() {
        guard let take = current, phase.isListening || !take.isRevealed else { return }
        stopClock()
        take.length = Date().timeIntervalSince(take.began)
        take.isRevealed = true
        phase = .finishing
        Sounds.stop()

        let previous = line
        let recorder = recorder
        let letGo = Date()
        line = Task { [weak self] in
            await withCheckedContinuation { done in recorder.stop { done.resume() } }
            // Read before the next dictation resets the meter.
            let isDead = recorder.meter.isDead
            let released = Date()
            do {
                let outcome = try await take.utterance.finish()
                Log.write(String(format: "%.1f s of speech, microphone closed %.0f ms after release, text %.0f ms later, doubt: %@",
                                 take.length, released.timeIntervalSince(letGo) * 1_000, Date().timeIntervalSince(released) * 1_000, outcome.doubt?.rawValue ?? "none"))
                await previous?.value
                await self?.arrive(outcome, of: take, isDead: isDead)
            } catch is CancellationError {
                await previous?.value
            } catch {
                await previous?.value
                self?.keep(take, because: error)
            }
        }
    }

    // ------------------------------------------------------------ result

    private func arrive(_ outcome: Utterance.Outcome, of take: Take, isDead: Bool) async {
        let isShown = current === take
        let text = outcome.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if isShown { fail(isDead ? .microphoneMuted : .nothingHeard) }
            return
        }
        lastText = text
        if isShown { live.finish(text) }

        let app = NSWorkspace.shared.frontmostApplication?.localizedName
        let result: Inserter.Result
        if Preferences.shared.autoPaste {
            result = await Inserter.insert(text)
        } else {
            Inserter.copy(text)
            result = .copied
        }
        History.shared.add(Entry(date: take.began, duration: take.length, text: text,
                                 rawText: differs(outcome.heard, text) ? outcome.heard : nil,
                                 app: result == .inserted ? app : nil))
        guard current === take else { return }
        phase = .done(Receipt(words: Words.count(text), app: app, result: result))
        rest(after: result == .inserted ? 1.25 : 3.2)
    }

    private func differs(_ a: String, _ b: String) -> Bool { !a.isEmpty && Words.keys(a) != Words.keys(b) }

    /// No text, but the recording is safe.
    private func keep(_ take: Take, because error: Error) {
        Log.write("failed after \(Int(take.length)) s: \(error)")
        let saved = History.shared.keep(pcm: take.utterance.pcm)
        guard current === take else { return }
        failedTake = saved
        fail(Self.failure(from: error))
    }

    static func failure(from error: Error) -> Failure {
        guard let error = error as? LiveError else { return .offline }
        switch error {
        case .refused(let status):
            if status == 401 || status == 403 { return .keyRefused }
            if status == 404 { return .relayMissing }
            return .server(status)
        case .rejected(_, let message): return .gemini(message)
        case .unreachable, .dropped, .timeout: return .offline
        }
    }

    // ------------------------------------------------------------ again

    /// "Try again" on the bar.
    func retry() {
        guard let saved = failedTake, let pcm = try? Data(contentsOf: saved.url),
              let utterance = utterance(for: pcm) else { dismiss(); return }
        rest?.cancel()
        let take = Take(utterance, handsFree: false)
        take.length = saved.duration
        take.isRevealed = true
        current = take
        failedTake = nil
        live.reset()
        utterance.onPreview = { [weak self] text in
            let shown = Tidy.preview(text)
            DispatchQueue.main.async { if self?.current === take { self?.live.show(shown) } }
        }
        phase = .finishing
        let previous = line
        line = Task { [weak self] in
            do {
                let outcome = try await utterance.finish()
                await previous?.value
                History.shared.discard(saved)
                await self?.arrive(outcome, of: take, isDead: false)
            } catch is CancellationError {
                await previous?.value
            } catch {
                await previous?.value
                guard let self, self.current === take else { return }
                self.failedTake = saved
                self.fail(Self.failure(from: error))
            }
        }
    }

    /// "Try again" on the history page. The text goes to the clipboard,
    /// because there is no cursor to put it at.
    func resend(_ saved: UnsentTake) async -> Failure? {
        guard !resending.contains(saved.id), let pcm = try? Data(contentsOf: saved.url),
              let utterance = utterance(for: pcm) else { return .notSetUp }
        resending.insert(saved.id)
        defer { resending.remove(saved.id) }
        do {
            let outcome = try await utterance.finish()
            History.shared.discard(saved)
            guard !outcome.text.isEmpty else { return .nothingHeard }
            lastText = outcome.text
            Inserter.copy(outcome.text)
            History.shared.add(Entry(date: saved.date, duration: saved.duration, text: outcome.text,
                                     rawText: differs(outcome.heard, outcome.text) ? outcome.heard : nil))
            return nil
        } catch {
            return Self.failure(from: error)
        }
    }

    private func utterance(for pcm: Data) -> Utterance? {
        let preferences = Preferences.shared
        guard let target = preferences.target else { return nil }
        let utterance = Utterance(.init(
            target: target, mode: preferences.verbatim ? .verbatim : .smart,
            languages: preferences.language.id.isEmpty ? [] : [preferences.language.id],
            vocabulary: preferences.vocabulary))
        utterance.append(pcm)
        return utterance
    }

    // ------------------------------------------------------------ endings

    private func fail(_ failure: Failure) {
        stopClock()
        listener.reset()
        if !failure.isHint { Sounds.failure() }
        phase = .failed(failure)
        // Something with a button stays longer than something to read.
        rest(after: failure.isHint ? 2.4 : 9)
    }

    /// The bar goes back to sleep.
    func dismiss() {
        rest?.cancel()
        guard !phase.isBusy else { return }
        current = nil
        settle(.idle)
    }

    private func rest(after seconds: Double) {
        rest?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        rest = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// The pointer is on the message: somebody is reading it.
    func holdMessage(_ hold: Bool) {
        guard case .failed = phase else { return }
        hold ? rest?.cancel() : rest(after: 4)
    }

    private func settle(_ phase: Phase) { if self.phase != phase { self.phase = phase } }

    /// Freezes a moment for the screenshots.
    func pose(_ phase: Phase, text: String = "", final: String? = nil, link: Utterance.Link = .live, seconds: Double = 7) {
        guard Demo.isOn else { return }
        live.reset()
        if !text.isEmpty { live.show(text) }
        if let final { live.finish(final) }
        startedAt = Date().addingTimeInterval(-seconds)
        self.link = link
        self.phase = phase
    }
}

/// The words on the card. An object of its own, so that a new word redraws
/// the card and nothing else.
@MainActor
final class LiveText: ObservableObject {
    @Published private(set) var words: [Word] = []
    /// The words the clean-up has changed. They light up for a moment.
    @Published private(set) var polished: Set<Int> = []
    @Published private(set) var isFinal = false

    private var tracker = WordTracker()

    func reset() {
        tracker.reset()
        words = []
        polished = []
        isFinal = false
    }

    func show(_ text: String) {
        guard !isFinal else { return }
        tracker.update(to: text)
        if tracker.words != words { words = tracker.words }
    }

    func finish(_ text: String) {
        let before = Dictionary(words.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        tracker.update(to: text)
        polished = Set(tracker.words.filter { before[$0.id] != $0.text }.map(\.id))
        // Without a preview everything would be "changed".
        if before.isEmpty { polished = [] }
        isFinal = true
        words = tracker.words
    }
}
