import SwiftUI

// The first minutes. Three steps with one thing to do each, and at the end
// the user has dictated a sentence.

enum SetupStep: Int, CaseIterable { case connect, permissions, tryout }

struct SetupFlow: View {
    @EnvironmentObject var navigation: Navigation
    @EnvironmentObject var status: SystemStatus
    @EnvironmentObject var connection: ConnectionModel

    var body: some View {
        Group {
            switch navigation.step {
            case .connect:
                ConnectStep {
                    Spacer()
                    Button(tr("Continue", "Weiter")) {
                        connection.leave()
                        navigation.step = .permissions
                    }
                    .buttonStyle(.main)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!connection.isConnected)
                }
            case .permissions:
                permissions
            case .tryout:
                Tryout()
            }
        }
        .animation(Motion.fade, value: navigation.step)
    }

    private var permissions: some View {
        Step(title: tr("Two permissions", "Zwei Berechtigungen"),
             text: tr("macOS asks for them, because this app hears and types.", "macOS verlangt sie, weil diese App hört und schreibt.")) {
            VStack(alignment: .leading, spacing: 22) {
                MicrophonePermission()
                AccessibilityPermission()
            }
        } buttons: {
            Button(tr("Back", "Zurück")) { navigation.step = .connect }.buttonStyle(.quiet)
            Spacer()
            // Not everybody may change these settings on their Mac. A click on
            // the bar and the clipboard work without them.
            if !status.allGranted {
                Button(tr("Later", "Später")) { navigation.step = .tryout }.buttonStyle(.quiet)
            }
            Button(tr("Continue", "Weiter")) { navigation.step = .tryout }
                .buttonStyle(.main)
                .keyboardShortcut(.defaultAction)
                .disabled(!status.allGranted)
        }
    }
}

private struct Tryout: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var navigation: Navigation
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        Step(title: tr("Try it", "Probier es aus")) {
            VStack(alignment: .leading, spacing: 18) {
                HowTo(size: 17)
                TextEditor(text: $text)
                    .font(.system(size: 15))
                    .focused($isTyping)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(height: 130)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
                    .accessibilityLabel(tr("Text field for trying it out", "Textfeld zum Ausprobieren"))
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(tr("Another key", "Andere Taste"))
                        Spacer()
                        HotkeyMenu()
                    }
                    if preferences.hotkey.usesFn { FnWarning() }
                    // From the disk image it would be an empty promise.
                    if !Place.isTemporary {
                        HStack {
                            Text(tr("Start at login", "Beim Anmelden starten")).accessibilityHidden(true)
                            Spacer()
                            Toggle(tr("Start at login", "Beim Anmelden starten"), isOn: $navigation.startsAtLogin)
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    }
                }
            }
        } buttons: {
            Button(tr("Back", "Zurück")) { navigation.step = .permissions }.buttonStyle(.quiet)
            Spacer()
            Button(tr("Done", "Fertig")) { finish() }.buttonStyle(.main)
        }
        .onAppear { isTyping = true }
    }

    private func finish() {
        if let problem = LaunchAtLogin.set(navigation.startsAtLogin) { Log.write("start at login was refused: \(problem)") }
        preferences.setupDone = true
        navigation.section = .history
        navigation.isSettingUp = false
    }
}
