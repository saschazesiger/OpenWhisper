import SwiftUI

// The first minutes. Four steps, each with one thing to do, and at the end
// the user has dictated a sentence.

enum SetupStep: Int, CaseIterable { case welcome, connection, permissions, tryout }

struct SetupFlow: View {
    @EnvironmentObject var navigation: Navigation
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var status: SystemStatus
    @EnvironmentObject var connection: ConnectionModel
    @EnvironmentObject var dictation: Dictation

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch navigation.step {
                case .welcome: welcome.transition(slide)
                case .connection: connecting.transition(slide)
                case .permissions: permissions.transition(slide)
                case .tryout: Tryout().transition(slide)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .background(Tone.page)
        .animation(Motion.morph, value: navigation.step)
    }

    private let slide = AnyTransition.asymmetric(insertion: .blurIn(scale: 0.97, offset: 14), removal: .opacity)

    // ------------------------------------------------------------ steps

    private var welcome: some View {
        VStack(spacing: 26) {
            Spacer()
            Image(nsImage: Demo.icon ?? NSApp.applicationIconImage).resizable().frame(width: 104, height: 104)
                .shadow(color: Theme.violet.opacity(0.45), radius: 26, y: 12)
            VStack(spacing: 9) {
                Text(tr("Speak. It's written.", "Sprich. Es steht schon da.")).font(.system(size: 34, weight: .bold))
                Text(tr("Hold a key, talk, let go. Your words appear live and land cleaned up at your cursor, in every app.",
                        "Taste halten, reden, loslassen. Deine Worte erscheinen live und landen bereinigt an deinem Cursor, in jeder App."))
                    .font(.system(size: 15)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 460)
            }
            HStack(spacing: 12) {
                fact("bolt.fill", tr("Text while you speak", "Text, während du sprichst"))
                fact("sparkles", tr("Without um and er", "Ohne Äh und Ähm"))
                fact("lock.fill", tr("Your own server", "Dein eigener Server"))
            }
            .padding(.top, 6)
            Spacer()
        }
        .padding(40)
    }

    private func fact(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Theme.violet)
            Text(text)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 14).frame(height: 36)
        .background(Capsule().fill(Theme.violet.opacity(0.10)))
    }

    private var connecting: some View {
        Page(title: tr("Connect your server", "Verbinde deinen Server"),
             subtitle: tr("OpenWhisper talks to Gemini through LiteLLM, so the Google key stays on your server. No server yet? Below, “I start from scratch” builds one for you.",
                          "OpenWhisper spricht über LiteLLM mit Gemini, so bleibt der Google-Schlüssel auf deinem Server. Noch keinen? Unten baut dir «Ich fange bei null an» einen.")) {
            ConnectionForm()
            Prerequisites()
        }
    }

    private var permissions: some View {
        Page(title: tr("Two permissions", "Zwei Berechtigungen"),
             subtitle: tr("macOS asks for them, because an app that hears and types should not do so unnoticed.",
                          "macOS verlangt sie, weil eine App, die hört und schreibt, das nicht unbemerkt tun soll.")) {
            Permissioning()
        }
    }

    // ------------------------------------------------------------ footer

    private var footer: some View {
        HStack {
            Button(tr("Back", "Zurück")) { move(-1) }
                .buttonStyle(.quiet)
                .opacity(navigation.step == .welcome ? 0 : 1)
                .disabled(navigation.step == .welcome)
            Spacer()
            HStack(spacing: 7) {
                ForEach(SetupStep.allCases, id: \.self) { step in
                    Capsule().fill(step == navigation.step ? AnyShapeStyle(Theme.violet) : AnyShapeStyle(Color.primary.opacity(0.16)))
                        .frame(width: step == navigation.step ? 22 : 7, height: 7)
                }
            }
            .accessibilityHidden(true)
            Spacer()
            if !isDone, navigation.step != .welcome {
                Button(tr("Later", "Später")) { advance() }.buttonStyle(.quiet)
            }
            Button(navigation.step == .tryout ? tr("Finish", "Fertig") : tr("Continue", "Weiter")) { advance() }
                .buttonStyle(.main)
                .keyboardShortcut(.defaultAction)
                .disabled(!isDone)
        }
        .padding(.horizontal, 26)
        .frame(height: 68)
        .background(Tone.page)
        .overlay(alignment: .top) { Rectangle().fill(Tone.line.opacity(0.6)).frame(height: 1) }
    }

    private var isDone: Bool {
        switch navigation.step {
        case .welcome, .tryout: return true
        case .connection: return preferences.isVerified
        case .permissions: return status.allGranted
        }
    }

    private func move(_ by: Int) {
        if let step = SetupStep(rawValue: navigation.step.rawValue + by) { navigation.step = step }
    }

    private func advance() {
        if navigation.step == .tryout {
            preferences.setupDone = true
            navigation.isSettingUp = false
            navigation.section = .home
        } else {
            move(1)
        }
    }
}

private struct Tryout: View {
    @EnvironmentObject var preferences: Preferences
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        Page(title: tr("Try it", "Probier es aus"),
             subtitle: tr("Hold the key, say a sentence with an um in it, and let go.",
                          "Halte die Taste, sag einen Satz mit einem Ähm drin und lass los.")) {
            HStack(spacing: 12) {
                Text(tr("Hold", "Halte"))
                KeyCap(text: preferences.hotkey.label, size: 17)
                Text(tr("and speak", "und sprich"))
            }
            .font(.system(size: 16, weight: .medium))
            TextEditor(text: $text)
                .font(.system(size: 16))
                .focused($isTyping)
                .scrollContentBackground(.hidden)
                .padding(14)
                .frame(height: 170)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tone.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(text.isEmpty ? Tone.line : Theme.mint, lineWidth: text.isEmpty ? 1 : 2))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(tr("Your text lands here", "Hier landet dein Text"))
                            .font(.system(size: 16)).foregroundStyle(.tertiary).padding(.horizontal, 19).padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                }
                .animation(Motion.soft, value: text.isEmpty)
            VStack(alignment: .leading, spacing: 8) {
                tip("hand.tap", tr("Tap the key twice to keep both hands free. Tap again to finish.",
                                   "Tipp die Taste zweimal an, dann hast du die Hände frei. Nochmal tippen beendet."))
                tip("escape", tr("Escape discards a dictation.", "Escape verwirft ein Diktat."))
                tip("cursorarrow.click", tr("The bar at the bottom of the screen works with a click as well.",
                                            "Die Leiste unten am Bildschirm funktioniert auch mit einem Klick."))
            }
        }
        .onAppear { isTyping = true }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).foregroundStyle(Theme.violet).frame(width: 20)
            Text(text).foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
    }
}
