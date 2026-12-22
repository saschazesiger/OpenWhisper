import SwiftUI

// The bar at the bottom of the screen. One shape that only changes: a thin
// line at rest, a hint under the pointer, the voice while speaking, a tick at
// the end.

struct Bar: View {
    @EnvironmentObject var dictation: Dictation
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var stage: StageModel
    @Environment(\.isCalm) private var isCalm

    /// What the bar looks like. Phases that look the same are the same here.
    private enum Look: Equatable {
        case hidden, line, hint, voice, handsFree, thinking, tick, copied, message(String), actions(Dictation.Failure)

        var isAtRest: Bool { self == .line || self == .hint }
    }

    private var look: Look {
        switch dictation.phase {
        case .idle:
            if stage.isAwake, preferences.showIdleBar { return .hint }
            return preferences.showIdleBar ? .line : .hidden
        case .listening(let handsFree): return handsFree ? .handsFree : .voice
        case .finishing: return .thinking
        case .done(let receipt): return receipt.result == .inserted ? .tick : .copied
        case .failed(let failure):
            return failure.isHint ? .message(FailureText(failure).title) : .actions(failure)
        }
    }

    var body: some View {
        let look = look
        ZStack {
            content(look)
        }
        .frame(height: height(look))
        .frame(minWidth: minWidth(look))
        .padding(.horizontal, padding(look))
        .background {
            Surface(shape: Capsule(style: .continuous), edge: look == .line ? 0.24 : 0.1)
                .shadow(color: .black.opacity(look == .line ? 0.15 : 0.28), radius: look == .line ? 3 : 12, y: look == .line ? 1 : 4)
        }
        .touch(touchAction(look), look.isAtRest ? tr("Start dictation", "Diktat beginnen") : "", grow: look == .line ? 8 : look == .hint ? 6 : 0)
        .opacity(look == .hidden ? 0 : (look == .line && preferences.hotkeyPaused ? 0.45 : 1))
        .animation(isCalm ? Motion.fade : Motion.glide, value: look)
    }

    // ------------------------------------------------------------ content

    @ViewBuilder
    private func content(_ look: Look) -> some View {
        switch look {
        case .hidden, .line:
            Color.clear.frame(width: 1, height: 1)
        case .hint:
            hint.transition(.opacity)
        case .voice, .handsFree, .thinking:
            // One view for all three, so the bars flow from one into the next.
            HStack(spacing: 13) {
                if look == .handsFree {
                    RoundButton(symbol: "xmark", isHot: stage.hovered == .cancel)
                        .touch(.cancel, tr("Discard dictation", "Diktat verwerfen"), grow: 5)
                        .transition(.opacity)
                }
                WaveBars(source: source(look))
                if look == .handsFree {
                    RoundButton(symbol: "checkmark", isHot: stage.hovered == .stop, isMain: true)
                        .touch(.stop, tr("Finish and insert", "Fertig, einfügen"), grow: 5)
                        .transition(.opacity)
                }
            }
            .transition(.opacity)
        case .tick:
            Tick(size: 15).transition(.opacity)
        case .copied:
            HStack(spacing: 8) {
                Tick(size: 12)
                Text(tr("Copied. Paste with", "Kopiert. Einsetzen mit")).font(.system(size: 12.5, weight: .medium))
                DarkKey("⌘ V")
            }
            .foregroundStyle(.white.opacity(0.92))
            .fixedSize()
            .transition(.opacity)
        case .message(let text):
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize()
                .transition(.opacity)
        case .actions(let failure):
            HStack(spacing: 7) {
                if failure.canRetry {
                    TextButton(text: tr("Try again", "Nochmal senden"), isHot: stage.hovered == .retry, isMain: true)
                        .touch(.retry, tr("Try again", "Nochmal senden"))
                }
                TextButton(text: FailureText(failure).button, isHot: stage.hovered == .fix, isMain: !failure.canRetry)
                    .touch(.fix, FailureText(failure).button)
                RoundButton(symbol: "xmark", isHot: stage.hovered == .dismiss)
                    .touch(.dismiss, tr("Close", "Schliessen"), grow: 3)
            }
            .transition(.opacity)
        }
    }

    private func source(_ look: Look) -> WaveBars.Source {
        if look == .thinking { return .thinking }
        if let level = stage.fixedLevel { return .level(level) }
        return .voice
    }

    private var hint: some View {
        HStack(spacing: 7) {
            if !preferences.hasConnection {
                Text(tr("Click to set up", "Klicken zum Einrichten"))
            } else if preferences.hotkeyPaused {
                Text(tr("Key paused. Click to speak", "Taste pausiert. Klicken und sprechen"))
            } else {
                Text(tr("Hold", "Halte"))
                DarkKey(preferences.hotkey.label)
                Text(tr("or click here", "oder klick hier"))
            }
        }
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(.white.opacity(0.9))
        .fixedSize()
    }

    // ------------------------------------------------------------ measures

    private func height(_ look: Look) -> CGFloat {
        switch look {
        case .hidden, .line: return 8
        case .handsFree, .actions: return 42
        default: return 36
        }
    }

    private func minWidth(_ look: Look) -> CGFloat {
        switch look {
        case .hidden, .line: return 46
        case .tick: return 36
        default: return 0
        }
    }

    private func padding(_ look: Look) -> CGFloat {
        switch look {
        case .hidden, .line, .tick: return 0
        case .handsFree, .actions: return 7
        case .voice, .thinking: return 18
        default: return 15
        }
    }

    /// The bar as a whole can be clicked while nothing happens. Later only its
    /// buttons can, but the pointer is still noticed.
    private func touchAction(_ look: Look) -> TouchZone.Action? {
        switch look {
        case .line, .hint: return .toggle
        case .voice, .handsFree, .actions: return TouchZone.Action.none
        case .hidden, .thinking, .tick, .copied, .message: return nil
        }
    }
}

// ---------------------------------------------------------------- Parts

private struct RoundButton: View {
    var symbol: String
    var isHot: Bool
    var isMain = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(isMain ? Color.black : Color.white)
            .frame(width: 28, height: 28)
            .background(Circle().fill(.white.opacity(fill)))
            .animation(Motion.fade, value: isHot)
    }

    private var fill: Double {
        if isMain { return isHot ? 1 : 0.92 }
        return isHot ? 0.24 : 0.12
    }
}

private struct TextButton: View {
    var text: String
    var isHot: Bool
    var isMain: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isMain ? Color.black : Color.white)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background(Capsule().fill(.white.opacity(fill)))
            .fixedSize()
            .animation(Motion.fade, value: isHot)
    }

    private var fill: Double {
        if isMain { return isHot ? 1 : 0.92 }
        return isHot ? 0.24 : 0.12
    }
}

/// It worked.
private struct Tick: View {
    var size: CGFloat

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Theme.good)
            .accessibilityHidden(true)
    }
}

private struct DarkKey: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(0.16)))
    }
}

// ---------------------------------------------------------------- Words for failures

struct FailureText {
    let title: String
    let detail: String
    let button: String

    @MainActor
    init(_ failure: Dictation.Failure) { self.init(failure, usesServer: Preferences.shared.usesServer) }

    init(_ failure: Dictation.Failure, usesServer: Bool) {
        let saved = tr("Your recording is saved.", "Deine Aufnahme ist gesichert.")
        let connection = tr("Check connection", "Verbindung prüfen")
        let settings = tr("Open settings", "Einstellungen öffnen")
        let sound = tr("Sound settings", "Toneinstellungen")
        switch failure {
        case .notSetUp:
            title = tr("Not set up yet", "Noch nicht eingerichtet")
            detail = tr("One key is missing, then you can start.", "Es fehlt noch ein Schlüssel, dann kann es losgehen.")
            button = tr("Set up", "Einrichten")
        case .microphoneAsked:
            title = tr("May I listen?", "Darf ich zuhören?")
            detail = tr("Allow the microphone, then dictate again.", "Erlaube das Mikrofon und diktiere dann nochmal.")
            button = settings
        case .microphoneNotAllowed:
            title = tr("The microphone is not allowed", "Das Mikrofon ist nicht erlaubt")
            detail = tr("Switch OpenWhisper on under Privacy & Security, Microphone.",
                        "Schalte OpenWhisper unter Datenschutz & Sicherheit, Mikrofon ein.")
            button = settings
        case .noMicrophone:
            title = tr("No microphone found", "Kein Mikrofon gefunden")
            detail = tr("Connect one, or choose it in the sound settings.",
                        "Schliess eines an oder wähle es in den Toneinstellungen.")
            button = sound
        case .microphoneFailed(let why):
            title = tr("The microphone did not start", "Das Mikrofon ist nicht gestartet")
            detail = why
            button = sound
        case .microphoneMuted:
            title = tr("The microphone is silent", "Das Mikrofon ist stumm")
            detail = tr("It is probably muted, or the wrong one is selected.",
                        "Wahrscheinlich ist es stummgeschaltet oder das falsche ausgewählt.")
            button = sound
        case .nothingHeard:
            title = tr("I heard nothing", "Ich habe nichts gehört")
            detail = ""
            button = ""
        case .tooShort:
            title = tr("Hold the key while you speak, or tap twice", "Beim Sprechen halten oder zweimal tippen")
            detail = ""
            button = ""
        case .keyRefused:
            title = tr("LiteLLM refuses the key", "LiteLLM lehnt den Schlüssel ab")
            detail = saved
            button = connection
        case .relayMissing:
            title = tr("The extension is missing on the server", "Auf dem Server fehlt die Erweiterung")
            detail = tr("LiteLLM runs without openwhisper_live.py. \(saved)", "LiteLLM läuft ohne openwhisper_live.py. \(saved)")
            button = connection
        case .offline:
            title = usesServer ? tr("The server cannot be reached", "Der Server ist nicht erreichbar") : tr("No connection", "Keine Verbindung")
            detail = saved
            button = connection
        case .gemini(let why):
            title = why.lowercased().contains("api key")
                ? tr("Google refuses the key", "Google lehnt den Schlüssel ab")
                : tr("Google refuses the dictation", "Google lehnt das Diktat ab")
            detail = why.prefix(160) + " " + saved
            button = connection
        case .googleAway:
            title = usesServer ? tr("Your server does not reach Google", "Dein Server erreicht Google nicht")
                               : tr("Google does not answer", "Google antwortet nicht")
            detail = tr("This often passes by itself. \(saved)", "Oft geht das von selbst vorbei. \(saved)")
            button = connection
        case .quota:
            title = tr("Google's quota is used up", "Das Kontingent bei Google ist aufgebraucht")
            detail = tr("Try again later, or switch on billing in Google AI Studio. \(saved)",
                        "Versuch es später nochmal oder aktiviere in Google AI Studio die Abrechnung. \(saved)")
            button = connection
        case .noText:
            title = tr("No text came back", "Es kam kein Text zurück")
            detail = tr("Is the right language chosen? \(saved)", "Stimmt die gewählte Sprache? \(saved)")
            button = settings
        case .server(let status):
            title = tr("The server reports error \(status)", "Der Server meldet Fehler \(status)")
            detail = saved
            button = connection
        }
    }
}
