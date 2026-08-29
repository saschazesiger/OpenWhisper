import AppKit
import AVFoundation
import Combine

// The whole flow in one place: key down, record, key up, transcribe, paste,
// remember. Everything else in the app either feeds this or displays it.

enum DictationState: Equatable {
    case idle
    case recording
    case transcribing
    case done(String)      // short confirmation, shown for a moment
    case failed(String)

    var isRecording: Bool { self == .recording }
    var isBusy: Bool { self == .recording || self == .transcribing }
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
            Task { _ = await Permissions.requestMicrophone() }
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

        guard let take = recorder.stop() else {
            Sounds.failure()
            state = .failed("Too short — hold the key while you speak.")
            Indicator.shared.hide(after: 1.6)
            resetLater()
            return
        }

        Sounds.stop()
        state = .transcribing

        let preferences = Preferences.shared
        let model = preferences.model
        let key = preferences.apiKey
        let prompt = preferences.systemPrompt
        let language = preferences.language
        let style = preferences.style

        Task { [weak self] in
            do {
                let result = try await OpenRouter.transcribe(
                    wav: take.wav, model: model, key: key, systemPrompt: prompt)
                self?.finish(result, duration: take.duration, model: model,
                                   language: language, style: style)
            } catch {
                self?.failTranscription(error)
            }
        }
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

    private func finish(_ result: Transcription, duration: TimeInterval, model: String,
                        language: SpokenLanguage, style: TranscriptStyle) {
        lastText = result.text

        let previousClipboard = Preferences.shared.restoreClipboard ? Clipboard.current : nil
        Clipboard.copy(result.text)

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
            date: Date(), duration: duration, model: model, text: result.text,
            cost: result.cost, audioTokens: result.audioTokens,
            outputTokens: result.outputTokens,
            language: language.rawValue, style: style.rawValue))

        let words = result.text.split(separator: " ").count
        state = .done("\(words) word\(words == 1 ? "" : "s") "
                      + (Preferences.shared.autoPaste && Permissions.hasAccessibility
                         ? "inserted" : "copied"))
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
            guard let self, !self.state.isRecording, self.state != .transcribing else { return }
            self.state = .idle
        }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
