import SwiftUI

// The bar at the bottom of the screen. One shape that never disappears, only
// changes: a thin line at rest, a hint under the pointer, the voice while
// speaking, a tick at the end.

struct Bar: View {
    @EnvironmentObject var dictation: Dictation
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var stage: StageModel
    @Environment(\.isCalm) private var isCalm

    /// What the bar looks like. Phases that look the same are the same here.
    private enum Look: Equatable {
        case hidden, line, hint, voice, handsFree, thinking, tick, copied, message(String), actions(Dictation.Failure)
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
            ZStack {
                GlassBackground(shape: Capsule(style: .continuous), tint: look == .line ? 0.62 : 0.84)
                    .shadow(color: .black.opacity(look == .line ? 0.22 : 0.38), radius: look == .line ? 4 : 14, y: look == .line ? 1 : 6)
                if look == .voice || look == .handsFree {
                    if isCalm {
                        Capsule().strokeBorder(Theme.voice, lineWidth: 1.4)
                    } else {
                        LightRing(radius: 30, fixedLevel: stage.fixedLevel).transition(.opacity)
                    }
                }
            }
        }
        .modifier(BarTouch(look: touchKind(look)))
        .scaleEffect(look == .hidden ? 0.4 : 1, anchor: .bottom)
        .opacity(look == .hidden ? 0 : (look == .line && preferences.hotkeyPaused ? 0.45 : 1))
        .animation(isCalm ? Motion.still : Motion.morph, value: look)
    }

    // ------------------------------------------------------------ content

    @ViewBuilder
    private func content(_ look: Look) -> some View {
        switch look {
        case .hidden, .line:
            Color.clear.frame(width: 1, height: 1)
        case .hint:
            hint.transition(.blurIn(scale: 0.7))
        case .voice, .handsFree, .thinking:
            // One view for all three, so the bars flow from one into the next.
            HStack(spacing: 13) {
                if look == .handsFree {
                    RoundButton(symbol: "xmark", isHot: stage.hovered == .cancel)
                        .touch(.cancel, tr("Discard dictation", "Diktat verwerfen"), grow: 5)
                        .transition(.blurIn(scale: 0.3))
                }
                WaveBars(source: look == .thinking ? .thinking : stage.fixedLevel.map { .level($0) } ?? .voice)
                    .scaleEffect(x: look == .thinking ? 0.62 : 1, y: 1)
                    .frame(width: look == .thinking ? 58 : nil)
                if look == .handsFree {
                    RoundButton(symbol: "checkmark", isHot: stage.hovered == .stop, isMain: true)
                        .touch(.stop, tr("Finish and insert", "Fertig, einfügen"), grow: 5)
                        .transition(.blurIn(scale: 0.3))
                }
            }
            .transition(.blurIn(scale: 0.6))
        case .tick:
            Tick().frame(width: 17, height: 17).transition(.blurIn(scale: 0.4))
        case .copied:
            HStack(spacing: 8) {
                Tick().frame(width: 14, height: 14)
                Text(tr("Copied. Paste with", "Kopiert. Einfügen mit")).font(.system(size: 12.5, weight: .medium))
                DarkKey("⌘ V")
            }
            .foregroundStyle(.white.opacity(0.92))
            .fixedSize()
            .transition(.blurIn(scale: 0.6))
        case .message(let text):
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize()
                .transition(.blurIn(scale: 0.6))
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
            .transition(.blurIn(scale: 0.6))
        }
    }

    private var hint: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.voice)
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
        case .thinking: return 16
        case .voice: return 20
        default: return 15
        }
    }

    private func touchKind(_ look: Look) -> BarTouch.Kind {
        switch look {
        case .line: return .start(8)
        case .hint: return .start(6)
        case .voice, .handsFree, .actions: return .watch
        case .hidden, .thinking, .tick, .copied, .message: return .nothing
        }
    }
}

/// The bar as a whole can be clicked while nothing happens. Later only its
/// buttons can, but the pointer is still noticed.
private struct BarTouch: ViewModifier {
    enum Kind { case nothing, watch, start(CGFloat) }
    var look: Kind

    func body(content: Content) -> some View {
        switch look {
        case .nothing: content.touchNothing()
        case .watch: content.touch(.none, "")
        case .start(let grow): content.touch(.toggle, tr("Start dictation", "Diktat beginnen"), grow: grow)
        }
    }
}

private extension View {
    func touchNothing() -> some View { background(Color.clear) }
}

// ---------------------------------------------------------------- Parts

private struct RoundButton: View {
    var symbol: String
    var isHot: Bool
    var isMain = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(isMain ? .white : .white.opacity(isHot ? 1 : 0.78))
            .frame(width: 28, height: 28)
            .background {
                if isMain { Circle().fill(Theme.button) } else { Circle().fill(.white.opacity(isHot ? 0.22 : 0.11)) }
            }
            .overlay(Circle().strokeBorder(.white.opacity(isMain ? 0.28 : 0.08), lineWidth: 1))
            .brightness(isMain && isHot ? 0.1 : 0)
            .scaleEffect(isHot ? 1.08 : 1)
            .animation(Motion.word, value: isHot)
    }
}

private struct TextButton: View {
    var text: String
    var isHot: Bool
    var isMain: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white.opacity(isMain ? 1 : 0.86))
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background {
                if isMain { Capsule().fill(Theme.button) } else { Capsule().fill(.white.opacity(isHot ? 0.2 : 0.1)) }
            }
            .overlay(Capsule().strokeBorder(.white.opacity(isMain ? 0.28 : 0.08), lineWidth: 1))
            .brightness(isMain && isHot ? 0.1 : 0)
            .fixedSize()
            .animation(Motion.word, value: isHot)
    }
}

struct DarkKey: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
    }
}

// ---------------------------------------------------------------- Words for failures

struct FailureText {
    let title: String
    let detail: String
    let button: String

    init(_ failure: Dictation.Failure) {
        let connection = tr("Check connection", "Verbindung prüfen")
        let saved = tr("Your recording is saved.", "Deine Aufnahme ist gesichert.")
        switch failure {
        case .notSetUp:
            title = tr("Not set up yet", "Noch nicht eingerichtet")
            detail = tr("OpenWhisper needs the address of your LiteLLM server and a key.",
                        "OpenWhisper braucht die Adresse deines LiteLLM-Servers und einen Schlüssel.")
            button = tr("Set up", "Einrichten")
        case .microphoneAsked:
            title = tr("May I listen?", "Darf ich zuhören?")
            detail = tr("Allow the microphone in the system's question. Then dictate again.",
                        "Erlaube das Mikrofon in der Frage des Systems. Danach nochmal diktieren.")
            button = tr("Open settings", "Einstellungen öffnen")
        case .microphoneNotAllowed:
            title = tr("The microphone is not allowed", "Das Mikrofon ist nicht erlaubt")
            detail = tr("Switch OpenWhisper on under Privacy & Security, Microphone.",
                        "Schalte OpenWhisper unter Datenschutz & Sicherheit, Mikrofon ein.")
            button = tr("Open settings", "Einstellungen öffnen")
        case .noMicrophone:
            title = tr("No microphone found", "Kein Mikrofon gefunden")
            detail = tr("Connect one, or choose it in the sound settings.",
                        "Schliess eines an oder wähle es in den Toneinstellungen.")
            button = tr("Sound settings", "Toneinstellungen")
        case .microphoneFailed(let why):
            title = tr("The microphone did not start", "Das Mikrofon ist nicht gestartet")
            detail = why
            button = tr("Sound settings", "Toneinstellungen")
        case .microphoneMuted:
            title = tr("The microphone is silent", "Das Mikrofon ist stumm")
            detail = tr("Not a single sound arrived. It is probably muted, or the wrong one is selected.",
                        "Es kam kein einziger Ton an. Wahrscheinlich ist es stummgeschaltet oder das falsche ausgewählt.")
            button = tr("Sound settings", "Toneinstellungen")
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
            detail = tr("It is wrong, expired, or not allowed for this model. \(saved)",
                        "Er ist falsch, abgelaufen oder für dieses Modell nicht erlaubt. \(saved)")
            button = connection
        case .relayMissing:
            title = tr("The extension is missing on the server", "Auf dem Server fehlt die Erweiterung")
            detail = tr("LiteLLM answers, but without openwhisper_live.py. \(saved)",
                        "LiteLLM antwortet, aber ohne openwhisper_live.py. \(saved)")
            button = connection
        case .offline:
            title = tr("The server cannot be reached", "Der Server ist nicht erreichbar")
            detail = saved
            button = connection
        case .gemini(let why):
            title = tr("Gemini refused the dictation", "Gemini hat das Diktat abgelehnt")
            detail = why.prefix(160) + " " + saved
            button = connection
        case .googleAway:
            title = tr("Your server does not reach Google", "Dein Server erreicht Google nicht")
            detail = tr("LiteLLM answers, but Gemini does not. Often this passes by itself. \(saved)",
                        "LiteLLM antwortet, Gemini aber nicht. Oft geht das von selbst vorbei. \(saved)")
            button = connection
        case .quota:
            title = tr("Google's quota is used up", "Das Kontingent bei Google ist aufgebraucht")
            detail = tr("The free tier has limits per minute and per day. Try again later, or switch on billing in Google AI Studio. \(saved)",
                        "Das Gratiskontingent gilt pro Minute und pro Tag. Versuch es später nochmal oder aktiviere in Google AI Studio die Abrechnung. \(saved)")
            button = connection
        case .noText:
            title = tr("No text came back", "Es kam kein Text zurück")
            detail = tr("You were heard, but Gemini sent nothing. Is the right language chosen? \(saved)",
                        "Du warst zu hören, aber Gemini hat nichts geschickt. Stimmt die gewählte Sprache? \(saved)")
            button = connection
        case .server(let status):
            title = tr("The server reports error \(status)", "Der Server meldet Fehler \(status)")
            detail = saved
            button = connection
        }
    }
}
