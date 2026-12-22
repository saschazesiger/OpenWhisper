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
        /// LiteLLM answers, but Google does not.
        case googleAway
        case quota
        case server(Int)
        /// There was speech, and no text came back.
        case noText

        /// Nothing went wrong. A few words on the bar are enough.
        var isHint: Bool { self == .nothingHeard || self == .tooShort }

        var forLog: String {
            switch self {
            // What Google says may hold anything.
            case .gemini: return "gemini refused"
            case .microphoneFailed: return "microphone failed"
            default: return "\(self)"
            }
        }

        /// Worth sending again without saying it again.
        var canRetry: Bool {
            switch self {
            case .keyRefused, .relayMissing, .offline, .gemini, .googleAway, .quota, .server, .noText: return true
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
        /// Seconds in which somebody was audibly speaking.
        var voice: TimeInterval = 0
        var isCancelled = false
        /// Sent again from a saved recording, which is still there.
        var isFromDisk = false
        /// Known, but not inserted yet.
        var text: String?
        /// Begun with the button in the app's own window.
        var isFromWindow = false
        /// What was on the bar before. If this turns out to be a shortcut and
        /// not a dictation, it comes back.
        var before: Shown?
        init(_ utterance: Utterance, handsFree: Bool) { self.utterance = utterance; self.handsFree = handsFree }
    }

    private struct Shown {
        var take: Take?
        var failure: Failure?
        var saved: UnsentTake?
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
    /// Every dictation without a text so far. Saved if the app has to quit.
    private var open: [Take] = []
    /// Something went wrong with an earlier dictation while a new one was
    /// being spoken. It is told as soon as there is room for it.
    private var missed: (failure: Failure, saved: UnsentTake?)?
    /// Keeps macOS from slowing down the timers of an app without a window.
    private var activity: NSObjectProtocol?

    private init() { if Demo.isOn { lastText = Demo.lastText } }

    func attach() {
        listener.onAction = { [weak self] in self?.perform($0) }
        HotkeyMonitor.shared.start()
        Sounds.prepare()
        recorder.prepare(microphone: Preferences.shared.microphone)

        // The lid closes, the screen locks: what was said until then counts,
        // and nobody is recorded who has left the desk.
        let center = NSWorkspace.shared.notificationCenter
        let locked = Notification.Name("com.apple.screenIsLocked")
        let moments: [(NotificationCenter, Notification.Name)] = [
            (center, NSWorkspace.willSleepNotification), (center, NSWorkspace.screensDidSleepNotification),
            (center, NSWorkspace.sessionDidResignActiveNotification), (DistributedNotificationCenter.default(), locked),
        ]
        for (center, name) in moments {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.phase.isListening else { return }
                    self.listener.reset()
                    self.finish()
                }
            }
        }
    }

    /// The app is about to quit. Nothing that was said goes with it.
    func saveOpenTakes() {
        for take in open where !take.isCancelled {
            if take.isFromDisk { continue }
            if let text = take.text {
                // Finished, and only waiting for its turn.
                History.shared.add(Entry(date: take.began, duration: take.length, text: text))
            } else {
                _ = History.shared.keep(pcm: take.utterance.pcm)
            }
        }
        open = []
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
            if wasVisible, phase == .idle { fail(.tooShort) }
        case .discard, .cancel: drop()
        }
    }

    // ------------------------------------------------------------ start

    /// Click on the bar, or the menu.
    func toggle(fromWindow: Bool = false) {
        if phase.isListening {
            listener.reset()
            finish()
        } else {
            listener.lockFromOutside()
            begin(handsFree: true, quietly: false)
            current?.isFromWindow = fromWindow
        }
    }

    /// Nothing was recorded, so the key means nothing any more either.
    private func refuse(_ failure: Failure) {
        listener.reset()
        fail(failure)
    }

    private func begin(handsFree: Bool, quietly: Bool) {
        // A key-up got lost. The sentence before is finished, not replaced.
        if phase.isListening { finish() }
        let before = shown
        rest?.cancel()
        let preferences = Preferences.shared
        guard let target = preferences.target else {
            refuse(.notSetUp)
            return
        }
        switch Permissions.microphone {
        case .authorized: break
        case .notDetermined:
            // The question would swallow the sentence. Ask now, dictate next.
            refuse(.microphoneAsked)
            Task { if await Permissions.requestMicrophone() { self.dismiss() } }
            return
        default:
            refuse(.microphoneNotAllowed)
            return
        }

        let utterance = Utterance(.init(
            target: target, mode: preferences.verbatim ? .verbatim : .smart,
            languages: preferences.language.id.isEmpty ? [] : [preferences.language.id],
            vocabulary: preferences.vocabulary))
        let take = Take(utterance, handsFree: handsFree)
        take.before = before
        current = take
        open.append(take)
        failedTake = nil
        link = .connecting
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                                                             reason: "Dictation")
        }
        live.reset()

        let verbatim = preferences.verbatim
        let english = preferences.language.id.hasPrefix("en")
        // The take holds the utterance, so the utterance must not hold it.
        utterance.onPreview = { [weak self, weak take] text in
            let shown = verbatim ? text : Tidy.preview(text, english: english)
            DispatchQueue.main.async {
                guard let self, let take, self.current === take, self.phase != .idle || !take.isRevealed else { return }
                self.live.show(shown)
            }
        }
        utterance.onLink = { [weak self, weak take] link in
            DispatchQueue.main.async { if let take, self?.current === take { self?.link = link } }
        }
        utterance.onFatal = { [weak self, weak take] error in
            Log.write("connection: \(error.forLog)")
            DispatchQueue.main.async { if let take, self?.current === take { self?.link = .interrupted } }
        }
        utterance.start()
        recorder.start(microphone: preferences.microphone, onAudio: { utterance.append($0) }, onFailure: { [weak self, weak take] error in
            DispatchQueue.main.async { if let self, let take { self.microphoneFailed(take, error) } }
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

    private func microphoneFailed(_ take: Take, _ error: RecorderError) {
        let failure: Failure
        switch error {
        case .noMicrophone: failure = .noMicrophone; Log.write("no microphone")
        case .failed(let detail): failure = .microphoneFailed(detail); Log.write("the microphone failed")
        }
        // Once the key is up, the recording is complete anyway.
        guard current === take, phase.isListening || !take.isRevealed else { return }
        listener.reset()
        if take.utterance.seconds > 1 {
            // Unplugged in the middle of a sentence. What was said until then
            // becomes text, and after that the reason is shown.
            missed = (failure, nil)
            finish()
        } else {
            abandon(take)
            // Otherwise the delayed reveal would show a bar without a microphone.
            take.isRevealed = true
            current = nil
            fail(failure)
        }
    }

    private func close(_ take: Take) { open.removeAll { $0 === take } }

    private func reveal(_ take: Take) {
        guard !take.isRevealed else { return }
        take.isRevealed = true
        let prepared = Date().timeIntervalSince(take.began) * 1_000
        Stage.shared.moveToCurrentScreen()
        startedAt = take.began
        phase = .listening(handsFree: take.handsFree)
        Sounds.start()
        // After the views have been built, so this is what the eye sees.
        DispatchQueue.main.async {
            Log.write(String(format: "bar shown after %.0f ms, %.0f of them before drawing", Date().timeIntervalSince(take.began) * 1_000, prepared))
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
        if recorder.meter.level > 0.38 { take.voice += 0.5 }
        let tooLong = now.timeIntervalSince(take.began) > GeminiLive.longestTake
        let forgotten = take.handsFree && now.timeIntervalSince(take.lastVoice) > 120
        // The key-up never came. Nobody is speaking on purpose any more.
        let orphaned = !take.handsFree && !listener.isActive
        if tooLong || forgotten || orphaned {
            Log.write(tooLong ? "stopped at the time limit" : forgotten ? "stopped after two minutes of silence" : "stopped, the key was let go unnoticed")
            listener.reset()
            finish()
        }
    }

    // ------------------------------------------------------------ stop

    /// Nothing was meant, or it was cancelled. Leaves no trace.
    private func drop() {
        guard let take = current, phase.isListening || !take.isRevealed else { return }
        stopClock()
        recorder.cancel()
        abandon(take)
        let before = take.before
        current = nil
        if let earlier = before?.take, open.contains(where: { $0 === earlier }) {
            resume(earlier)
        } else if let failure = before?.failure, !failure.isHint {
            failedTake = before?.saved
            fail(failure, quietly: true)
        } else {
            goOn()
        }
    }

    private func abandon(_ take: Take) {
        take.isCancelled = true
        take.utterance.cancel()
        close(take)
    }

    /// The bar shows an earlier dictation that is still on its way.
    private func resume(_ take: Take) {
        current = take
        live.reset()
        settle(.finishing)
    }

    /// The cross on the bar.
    func cancel() {
        listener.reset()
        if phase == .finishing, let take = current {
            current = nil
            abandon(take)
            goOn()
        } else {
            drop()
        }
    }

    /// What the bar shows once the current dictation has nothing more to say.
    private func goOn() {
        if let earlier = open.last {
            resume(earlier)
        } else if let missed {
            self.missed = nil
            current = nil
            failedTake = missed.saved
            fail(missed.failure)
        } else {
            current = nil
            settle(.idle)
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
        }
    }

    private var shown: Shown? {
        switch phase {
        case .finishing: return Shown(take: current)
        case .failed(let failure): return Shown(failure: failure, saved: failedTake)
        default: return nil
        }
    }

    /// Another key was chosen, or the key was paused. What was said counts.
    func keyWasReconfigured() {
        guard phase.isListening else { return }
        listener.reset()
        finish()
    }

    /// The end of a take that will never have a result. The bar must not
    /// wait for one.
    private func ended(_ take: Take) {
        close(take)
        if current === take { current = nil; goOn() }
    }

    private func stopClock() { clock?.invalidate(); clock = nil }

    private func finish() {
        guard let take = current, phase.isListening || !take.isRevealed else { return }
        stopClock()
        take.length = Date().timeIntervalSince(take.began)
        take.isRevealed = true
        take.before = nil

        let recorder = recorder
        let utterance = take.utterance
        let letGo = Date()
        // Asked for right here, so that it can never stop the next recording.
        // The meter is read before the next dictation resets it.
        let closed = AsyncStream<Bool> { done in
            recorder.stop {
                done.yield(recorder.meter.isDead)
                done.finish()
            }
        }
        // Away from the main thread, which is about to draw: the last words
        // must not wait for an animation.
        let answer = Task.detached(priority: .userInitiated) { () -> (outcome: Utterance.Outcome, isDead: Bool, released: Date) in
            var isDead = false
            for await silent in closed { isDead = silent }
            let released = Date()
            return (try await utterance.finish(), isDead, released)
        }
        phase = .finishing
        Sounds.stop()

        let previous = line
        line = Task { [weak self] in
            do {
                let (outcome, isDead, released) = try await answer.value
                Log.write(String(format: "%.1f s of speech, microphone closed %.0f ms after release, text %.0f ms later, doubt: %@",
                                 take.length, released.timeIntervalSince(letGo) * 1_000, Date().timeIntervalSince(released) * 1_000, outcome.doubt?.rawValue ?? "none"))
                if !outcome.text.isEmpty { take.text = outcome.text }
                await previous?.value
                await self?.arrive(outcome, of: take, isDead: isDead)
            } catch is CancellationError {
                await previous?.value
                self?.ended(take)
            } catch {
                let failure = await Self.diagnose(error)
                await previous?.value
                self?.keep(take, because: failure)
            }
        }
    }

    // ------------------------------------------------------------ result

    private func arrive(_ outcome: Utterance.Outcome, of take: Take, isDead: Bool, saved: UnsentTake? = nil) async {
        // Cancelled while it was waiting for the one before.
        guard !take.isCancelled else { return }
        let text = outcome.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if saved != nil || take.voice >= 2 {
                // Somebody spoke. An empty answer is no reason to throw that away.
                keep(take, because: .noText, saved: saved)
            } else {
                close(take)
                report(isDead ? .microphoneMuted : .nothingHeard, of: take, saved: nil)
            }
            return
        }
        close(take)
        if let saved { History.shared.discard(saved) }
        lastText = text
        if current === take { live.finish(text) }

        let app = NSWorkspace.shared.frontmostApplication?.localizedName
        let result: Inserter.Result
        // In the app's own window there is no text to continue, except where
        // dictation is being tried out.
        let isAtHome = NSApp.isActive && (take.isFromWindow || !Inserter.isEditingHere)
        if Preferences.shared.autoPaste, !isAtHome {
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
        if result == .copied { announce(tr("Copied. Paste with Command V.", "Kopiert. Einsetzen mit Befehl V.")) }
        rest(after: result == .inserted ? 1.25 : 3.2)
    }

    private func differs(_ a: String, _ b: String) -> Bool { !a.isEmpty && Words.keys(a) != Words.keys(b) }

    /// No text, but the recording is safe.
    private func keep(_ take: Take, because failure: Failure, saved: UnsentTake? = nil) {
        guard !take.isCancelled else { return }
        Log.write("failed after \(Int(take.length)) s: \(failure.forLog)")
        let saved = saved ?? History.shared.keep(pcm: take.utterance.pcm)
        close(take)
        report(failure, of: take, saved: saved)
    }

    /// Shows what went wrong, at once or as soon as nobody is speaking.
    private func report(_ failure: Failure, of take: Take, saved: UnsentTake?) {
        if current === take || !phase.isBusy {
            if current === take { current = nil }
            failedTake = saved
            fail(failure)
        } else if !failure.isHint {
            missed = (failure, saved)
        }
    }

    /// LiteLLM answers a WebSocket with 403 for a wrong key, for a missing
    /// extension and when its database is down. Only asking again tells.
    private static func diagnose(_ error: Error) async -> Failure {
        guard case .refused(let status)? = error as? LiveError, status == 401 || status == 403,
              let target = Preferences.shared.target else { return failure(from: error) }
        switch await ConnectionCheck.reason(server: target.server, key: target.key) {
        case .relayMissing?: return .relayMissing
        case .serverError(let status)?: return .server(status)
        case .noAnswer?, .hostNotFound?: return .offline
        default: return .keyRefused
        }
    }

    static func failure(from error: Error) -> Failure {
        guard let error = error as? LiveError else { return .offline }
        switch error {
        case .refused(let status):
            if status == 401 || status == 403 { return .keyRefused }
            if status == 404 { return .relayMissing }
            return .server(status)
        case .rejected(LiveError.quota, _): return .quota
        case .rejected("gemini_unreachable", _): return .googleAway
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
        take.isFromDisk = true
        current = take
        open.append(take)
        failedTake = nil
        live.reset()
        utterance.onPreview = { [weak self, weak take] text in
            let shown = Tidy.preview(text)
            DispatchQueue.main.async { if let take, self?.current === take { self?.live.show(shown) } }
        }
        phase = .finishing
        let previous = line
        line = Task { [weak self] in
            do {
                let outcome = try await utterance.finish()
                await previous?.value
                await self?.arrive(outcome, of: take, isDead: false, saved: saved)
            } catch is CancellationError {
                await previous?.value
                self?.ended(take)
            } catch {
                let failure = await Self.diagnose(error)
                await previous?.value
                self?.keep(take, because: failure, saved: saved)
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
            guard !outcome.text.isEmpty else { return .noText }
            History.shared.discard(saved)
            lastText = outcome.text
            Inserter.copy(outcome.text)
            History.shared.add(Entry(date: saved.date, duration: saved.duration, text: outcome.text,
                                     rawText: differs(outcome.heard, outcome.text) ? outcome.heard : nil))
            return nil
        } catch {
            return await Self.diagnose(error)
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

    private func fail(_ failure: Failure, quietly: Bool = false) {
        stopClock()
        Stage.shared.moveToCurrentScreen()
        if !failure.isHint, !quietly { Sounds.failure() }
        phase = .failed(failure)
        let text = FailureText(failure)
        if !quietly { announce(text.detail.isEmpty ? text.title : text.title + ". " + text.detail) }
        // Something with a button stays longer than something to read. Who
        // has it read aloud decides for themselves when it goes.
        if !failure.isHint, NSWorkspace.shared.isVoiceOverEnabled { rest?.cancel(); return }
        rest(after: failure.isHint ? 2.4 : 9)
    }

    private func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// The bar goes back to sleep.
    func dismiss() {
        rest?.cancel()
        guard !phase.isBusy else { return }
        current = nil
        goOn()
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
