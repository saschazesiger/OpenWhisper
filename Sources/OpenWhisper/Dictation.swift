import AppKit
import AVFoundation
import Combine

// The whole flow in one place: key down, record, key up, transcribe, paste,
// remember. Everything else in the app either feeds this or displays it.

enum DictationState: Equatable {
    case idle
    case recording
    case transcribing
    case polishing         // the optional second pass
    case done(String)      // short confirmation, shown for a moment
    case failed(String)

    var isRecording: Bool { self == .recording }
    var isWorking: Bool { self == .transcribing || self == .polishing }
    var isBusy: Bool { isRecording || isWorking }
}

@MainActor
final class Dictation: ObservableObject {
    static let shared = Dictation()

    @Published private(set) var state: DictationState = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var lastText: String = ""
    @Published var lastError: String?

    /// Set when a recording cannot even start — missing key, missing model,
    /// missing microphone. The UI turns this into a button that fixes it.
    @Published private(set) var blocker: Blocker?

    enum Blocker: Equatable {
        case notConfigured
        case microphoneDenied
        case accessibilityMissing
    }

    private let recorder = Recorder()
    private var ticker: Timer?
    private var resetWork: DispatchWorkItem?

    private init() {
        if Demo.isOn { lastText = Demo.lastText }
    }

    /// Wires the global hotkey to this controller. Called once at launch.
    func attach() {
        let monitor = HotkeyMonitor.shared
        monitor.onPress = { [weak self] in self?.begin() }
        monitor.onRelease = { [weak self] in self?.end() }
        monitor.onCancel = { [weak self] in self?.cancel(reason: "Cancelled.") }
        monitor.start()
    }

    /// Freezes a state that normally lasts a second, so the screenshot tool
    /// can photograph it. Does nothing outside demo mode.
    func pose(_ state: DictationState, level: Float = 0, elapsed: TimeInterval = 0) {
        guard Demo.isOn else { return }
        self.state = state
        self.level = level
        self.elapsed = elapsed
    }

    // ------------------------------------------------------------ start

    func begin() {
        guard !state.isRecording else { return }
        resetWork?.cancel()

        guard Preferences.shared.isConfigured else {
            fail("Finish the setup first — OpenWhisper needs an API key and a model.",
                 blocker: .notConfigured)
            return
        }

        switch Permissions.microphone {
        case .authorized:
            break
        case .notDetermined:
            // Asking mid-press would swallow the recording, so the sheet is
            // raised now and the user simply presses again.
            Task { [weak self] in
                if case .blocked(let why) = await Permissions.askForMicrophone() {
                    self?.lastError = why
                }
            }
            fail("Allow microphone access, then hold the key again.", blocker: .microphoneDenied)
            return
        default:
            fail("Microphone access is off for OpenWhisper.", blocker: .microphoneDenied)
            return
        }

        do {
            try recorder.start()
        } catch {
            fail(error.localizedDescription, blocker: nil)
            return
        }

        blocker = nil
        lastError = nil
        state = .recording
        elapsed = 0
        level = 0
        Sounds.start()
        Indicator.shared.show()

        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard state.isRecording else { return }
        level = recorder.pollLevel()
        elapsed = recorder.duration
        // A key can get stuck — in a remote desktop session, or when a game
        // grabs the keyboard. The cap makes that cost seconds, not dollars.
        if elapsed >= Preferences.shared.maxSeconds { end() }
    }

    // ------------------------------------------------------------ stop

    func end() {
        guard state.isRecording else { return }
        ticker?.invalidate()
        ticker = nil
        level = 0
        Log.write(String(format: "recorded %.1fs, loudest moment %.2f of the meter",
                         recorder.duration, recorder.peak))

        guard let take = recorder.stop() else {
            Sounds.failure()
            state = .failed("Too short — hold the key while you speak.")
            Indicator.shared.hide(after: 1.6)
            resetLater()
            return
        }

        Sounds.stop()
        state = .transcribing

        // Everything the request needs is read once, here: the user may open
        // settings and change a picker while the reply is in flight, and one
        // recording should be transcribed the way it was started.
        let preferences = Preferences.shared
        let model = preferences.model
        let key = preferences.apiKey
        let prompt = preferences.systemPrompt
        let language = preferences.language
        let style = preferences.style
        let rewriting = preferences.rewriteReady
        let rewriteModel = preferences.effectiveRewriteModel
        let instruction = preferences.rewriteInstruction

        Task { [weak self] in
            do {
                let transcript = try await OpenRouter.transcribe(
                    wav: take.wav, model: model, key: key, systemPrompt: prompt)

                var outcome = Outcome(text: transcript.text, duration: take.duration,
                                      model: model, cost: transcript.cost,
                                      audioTokens: transcript.audioTokens,
                                      outputTokens: transcript.outputTokens,
                                      language: language, style: style)

                if rewriting {
                    self?.state = .polishing
                    do {
                        let edited = try await OpenRouter.rewrite(
                            text: transcript.text, model: rewriteModel, key: key,
                            instruction: instruction)
                        outcome.raw = transcript.text
                        outcome.text = edited.text
                        outcome.rewriteModel = rewriteModel
                        outcome.rewriteCost = edited.cost
                    } catch {
                        // The words are already there; losing them because a
                        // second, optional request failed would be the worst
                        // possible trade. Keep the transcript, say so.
                        outcome.rewriteFailure =
                            (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    }
                }

                self?.finish(outcome)
            } catch {
                self?.failTranscription(error)
            }
        }
    }

    /// One finished dictation, from the microphone to the clipboard.
    private struct Outcome {
        var text: String
        var raw: String? = nil
        var duration: TimeInterval
        var model: String
        var cost: Double? = nil
        var audioTokens: Int? = nil
        var outputTokens: Int? = nil
        var rewriteModel: String? = nil
        var rewriteCost: Double? = nil
        var rewriteFailure: String? = nil
        var language: SpokenLanguage
        var style: TranscriptStyle
    }

    func cancel(reason: String) {
        guard state.isRecording else { return }
        ticker?.invalidate()
        ticker = nil
        recorder.cancel()
        level = 0
        state = .failed(reason)
        Indicator.shared.hide(after: 1.0)
        resetLater()
    }

    /// The menu bar's manual button: same flow, without the keyboard.
    func toggleManually() {
        if state.isRecording { end() } else { begin() }
    }

    // ------------------------------------------------------------ result

    private func finish(_ outcome: Outcome) {
        lastText = outcome.text

        let previousClipboard = Preferences.shared.restoreClipboard ? Clipboard.current : nil
        Clipboard.copy(outcome.text)

        if Preferences.shared.autoPaste {
            if Permissions.hasAccessibility {
                Clipboard.paste()
                if let previousClipboard {
                    // Long enough for the target app to have read the board.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        Clipboard.copy(previousClipboard)
                    }
                }
            } else {
                blocker = .accessibilityMissing
                lastError = "Text copied. Pasting needs Accessibility permission."
            }
        }

        History.shared.add(Entry(
            date: Date(), duration: outcome.duration, model: outcome.model, text: outcome.text,
            cost: (outcome.cost ?? 0) + (outcome.rewriteCost ?? 0) > 0
                ? (outcome.cost ?? 0) + (outcome.rewriteCost ?? 0) : nil,
            audioTokens: outcome.audioTokens, outputTokens: outcome.outputTokens,
            language: outcome.language.rawValue, style: outcome.style.rawValue,
            rawText: outcome.raw, rewriteModel: outcome.rewriteModel,
            rewriteCost: outcome.rewriteCost))

        if let failure = outcome.rewriteFailure {
            lastError = "The rewrite failed, so the plain transcript was used. \(failure)"
            state = .failed("Rewrite failed — transcript inserted")
            Indicator.shared.hide(after: 2.4)
            resetLater(after: 2.6)
            return
        }

        let words = outcome.text.split(separator: " ").count
        let verb = Preferences.shared.autoPaste && Permissions.hasAccessibility
            ? "inserted" : "copied"
        state = .done("\(words) word\(words == 1 ? "" : "s") \(verb)")
        Indicator.shared.hide(after: 1.2)
        resetLater()
    }

    private func failTranscription(_ error: Error) {
        Sounds.failure()
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        lastError = message
        state = .failed(message)
        Indicator.shared.hide(after: 3.0)
        resetLater(after: 3.2)
    }

    private func fail(_ message: String, blocker: Blocker?) {
        Sounds.failure()
        lastError = message
        self.blocker = blocker
        state = .failed(message)
        Indicator.shared.show()
        Indicator.shared.hide(after: 2.6)
        resetLater(after: 2.8)
        if blocker == .notConfigured { MainWindow.shared.startSetup() }
    }

    private func resetLater(after seconds: Double = 1.4) {
        resetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.state.isRecording, !self.state.isWorking else { return }
            self.state = .idle
        }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
