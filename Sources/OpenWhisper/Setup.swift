import AppKit
import AVFoundation
import SwiftUI

// First run. Five short steps, in the order the app actually needs them,
// each one finishable without leaving the window.

@MainActor
final class SetupState: ObservableObject {
    enum Step: Int, CaseIterable { case welcome, key, model, permissions, tryIt, done }

    @Published var active = false
    @Published var step: Step = .welcome

    func next() {
        if let next = Step(rawValue: step.rawValue + 1) { step = next }
    }

    func back() {
        if let previous = Step(rawValue: step.rawValue - 1) { step = previous }
    }
}

struct SetupFlow: View {
    @EnvironmentObject var setup: SetupState
    @EnvironmentObject var preferences: Preferences

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            // Centred while the step is short, scrolling once it is not.
            GeometryReader { proxy in
                ScrollView {
                    content
                        .padding(.horizontal, 40)
                        .padding(.vertical, 28)
                        .frame(maxWidth: 700, alignment: .leading)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .center)
                }
            }
            Divider()
            footer
        }
    }

    // ------------------------------------------------------------ chrome

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: Demo.icon ?? NSApp.applicationIconImage)
                .resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Welcome to OpenWhisper").font(.system(size: 15, weight: .semibold))
                Text("Five short steps. Two minutes, most of it waiting for a web page.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 5) {
                ForEach(SetupState.Step.allCases, id: \.rawValue) { step in
                    Capsule()
                        .fill(step.rawValue <= setup.step.rawValue ? accent : Color.secondary.opacity(0.25))
                        .frame(width: step == setup.step ? 18 : 7, height: 5)
                        .animation(.easeOut(duration: 0.2), value: setup.step)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        HStack {
            if setup.step != .welcome, setup.step != .done {
                Button("Back") { setup.back() }
            }
            Spacer()
            if setup.step == .done {
                Button("Start using OpenWhisper") { setup.active = false }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                if canSkip {
                    Button("Skip for now") { setup.next() }
                }
                Button(setup.step == .welcome ? "Get started" : "Continue") { setup.next() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinue)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
    }

    /// Key and model are the two things nothing works without.
    private var canContinue: Bool {
        switch setup.step {
        case .key:   return preferences.hasKey
        case .model: return preferences.hasModel
        default:     return true
        }
    }

    private var canSkip: Bool {
        setup.step == .permissions || setup.step == .tryIt
    }

    @ViewBuilder
    private var content: some View {
        switch setup.step {
        case .welcome:     WelcomeStep()
        case .key:         KeyStep()
        case .model:       ModelStep()
        case .permissions: PermissionStep()
        case .tryIt:       TryStep()
        case .done:        DoneStep()
        }
    }
}

// ---------------------------------------------------------------- Steps

private struct WelcomeStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Dictation that goes wherever you type")
                .font(.system(size: 24, weight: .semibold))
            Text("OpenWhisper sits in the menu bar and waits for one key. Hold it, say a sentence, "
                 + "let go — the text lands at your cursor, in any app.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Card {
                HStack(alignment: .top, spacing: 14) {
                    Feature(symbol: "key", title: "One key",
                            text: "Right Command by default. Any modifier, Fn included.")
                    Feature(symbol: "sparkles", title: "Your model",
                            text: "Every audio model on OpenRouter, priced up front.")
                    Feature(symbol: "lock", title: "Your Mac",
                            text: "No account, no telemetry. Audio is never saved.")
                }
            }

            Text("You will need a free OpenRouter account — that is where the transcription "
                 + "happens, and it is billed per recording. A minute of speech usually costs less "
                 + "than a cent.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Feature: View {
    var symbol: String
    var title: String
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(accent)
            Text(title).font(.system(size: 12.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct KeyStep: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var account: AccountStatus
    @State private var draft = ""
    @State private var checking = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect OpenRouter").font(.system(size: 20, weight: .semibold))
            Text("OpenRouter is the service that turns your voice into text. One account, every "
                 + "model, pay as you go.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Card(title: "Three clicks on their site") {
                NumberedLine(1, "Open openrouter.ai/keys and sign in — Google or GitHub works.")
                NumberedLine(2, "Press “Create Key”, give it any name, and copy the key.")
                NumberedLine(3, "Add a few dollars of credit under openrouter.ai/credits.")
                HStack(spacing: 8) {
                    Button("Open openrouter.ai/keys") {
                        NSWorkspace.shared.open(URL(string: "https://openrouter.ai/keys")!)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("Open credits page") {
                        NSWorkspace.shared.open(URL(string: "https://openrouter.ai/credits")!)
                    }
                    .controlSize(.small)
                }
            }

            Card(title: "Paste the key here") {
                HStack(spacing: 8) {
                    SecureField("sk-or-v1-…", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit { save() }
                    Button("Save", action: save)
                        .buttonStyle(.borderedProminent)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).count < 8 || checking)
                    if checking { ProgressView().controlSize(.small) }
                }
                if preferences.hasKey, problem == nil {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                        Text(accepted).font(.system(size: 12))
                    }
                }
                if let problem {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(problem).font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("The key is stored in your macOS keychain. It never leaves this Mac except in "
                     + "requests to openrouter.ai.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        .onAppear { if preferences.hasKey { Task { await account.refresh() } } }
    }

    private var accepted: String {
        guard let info = account.info else { return "Key stored." }
        if let remaining = info.remaining { return "Key accepted — \(remaining.asCost) of credit left." }
        return "Key accepted — \(info.usage.asCost) used so far."
    }

    private func save() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        checking = true
        problem = nil
        preferences.apiKey = key
        Task {
            await account.refresh()
            checking = false
            if let error = account.error {
                problem = error
                // A key OpenRouter rejects is worse than no key: it would
                // fail on every recording later.
                preferences.apiKey = ""
            } else {
                draft = ""
            }
        }
    }
}

private struct ModelStep: View {
    @EnvironmentObject var catalog: ModelCatalog
    @EnvironmentObject var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pick a model").font(.system(size: 20, weight: .semibold))
            Text("These are the models on OpenRouter that can listen to audio, straight from their "
                 + "API. OpenWhisper deliberately picks none for you: the choice decides both what "
                 + "you pay and how well it hears you.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Card {
                ModelPicker(purpose: .dictation,
                            selection: $preferences.model,
                            selectionName: $preferences.modelName,
                            height: 300)
            }

            Text("Not sure? A small, fast model marked “popular for dictation” is the usual "
                 + "starting point — it costs a fraction of a cent per minute and answers in about "
                 + "a second. You can change this any time in Settings.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task { await catalog.loadIfNeeded() }
    }
}

private struct PermissionStep: View {
    @EnvironmentObject var status: SystemStatus
    @State private var microphoneProblem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Two permissions").font(.system(size: 20, weight: .semibold))
            Text("macOS guards both of these, and it should. Here is exactly what each one is for.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)

            Card {
                PermissionRow(
                    title: "Microphone",
                    granted: status.microphone == .authorized,
                    text: "To hear you. Nothing is recorded unless your key is held down.",
                    action: status.microphone == .notDetermined ? "Ask now" : "Open settings",
                    handler: {
                        if status.microphone == .notDetermined {
                            Task {
                                if case .blocked(let why) = await Permissions.askForMicrophone() {
                                    microphoneProblem = why
                                }
                                status.refresh()
                            }
                        } else {
                            Permissions.openMicrophoneSettings()
                        }
                    })
                if let microphoneProblem {
                    NoticeBar(notice: Notice(kind: .error, text: microphoneProblem))
                }
                Divider()
                PermissionRow(
                    title: "Accessibility",
                    granted: status.accessibility,
                    text: "To notice your key while another app is in front, and to press "
                        + "Command-V for you afterwards. Without it the hotkey cannot work at all.",
                    action: "Open settings",
                    handler: {
                        Permissions.requestAccessibility()
                        Permissions.openAccessibilitySettings()
                    })
            }

            Card(title: "What you will see") {
                Text("In System Settings → Privacy & Security → Accessibility, switch OpenWhisper "
                     + "on. If it is not in the list, drag OpenWhisper from your Applications "
                     + "folder onto it, or press the + button.")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Text("Coming back here, the badges above turn green on their own — no restart.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct TryStep: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var dictation: Dictation
    @EnvironmentObject var status: SystemStatus
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Try it").font(.system(size: 20, weight: .semibold))
            Text("Click into the box, then hold your key and say a sentence. Let go and the words "
                 + "appear — exactly as they will in any other app.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Card(title: "Your key") {
                HotkeyField()
            }

            Card(title: "Test box") {
                TextEditor(text: $typed)
                    .font(.system(size: 13))
                    .frame(height: 110)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8)
                        .fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
                    .focused($focused)

                HStack(spacing: 8) {
                    stateDot
                    Text(stateText).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Spacer()
                    if !dictation.lastText.isEmpty {
                        Button("Copy last transcript") { Clipboard.copy(dictation.lastText) }
                            .controlSize(.small)
                    }
                }

                if !status.accessibility {
                    Text("Accessibility is still missing, so the hotkey will not fire. You can "
                         + "test from the menu bar instead: click the microphone icon → Start "
                         + "dictation.")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !dictation.lastText.isEmpty {
                Card(title: "What came back") {
                    Text(dictation.lastText).font(.system(size: 13)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { focused = true }
    }

    private var stateDot: some View {
        Circle()
            .fill(dictation.state.isRecording ? recordingRed
                  : (dictation.state.isWorking ? accent : Color.secondary.opacity(0.4)))
            .frame(width: 7, height: 7)
    }

    private var stateText: String {
        switch dictation.state {
        case .recording:           return "Listening…"
        case .transcribing:        return "Transcribing…"
        case .polishing:           return "Rewriting…"
        case .done(let message):   return message
        case .failed(let message): return message
        case .idle:                return "Hold \(preferences.hotkey.label) and speak."
        }
    }
}

private struct DoneStep: View {
    @EnvironmentObject var preferences: Preferences
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("That is everything").font(.system(size: 22, weight: .semibold))
            Text("OpenWhisper lives in the menu bar from now on. There is no window to keep open "
                 + "and nothing to start — hold your key in any app and speak.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Card {
                HStack(spacing: 10) {
                    Text("Your key:").font(.system(size: 13))
                    KeyCap(text: preferences.hotkey.label, size: 14)
                    Spacer()
                    Text(preferences.modelName.isEmpty ? preferences.model : preferences.modelName)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }

            Card(title: "Two last things") {
                SettingRow(label: "Start OpenWhisper with the Mac",
                           help: "So it is there the next time you log in.") {
                    Toggle("", isOn: Binding(
                        get: { launchAtLogin },
                        set: { value in
                            launchAtLogin = value
                            if LaunchAtLogin.set(value) != nil { launchAtLogin = LaunchAtLogin.isEnabled }
                        })).labelsHidden()
                }
                Divider()
                SettingRow(label: "Insert text at the cursor",
                           help: "Off means transcripts are only copied to the clipboard.") {
                    Toggle("", isOn: $preferences.autoPaste).labelsHidden()
                }
            }

            Text("One more thing worth knowing: the Rewrite page can send every transcript "
                 + "through a model a second time — to strip filler words, fix the grammar, or "
                 + "follow an instruction you write yourself, with a model of its own. It is off "
                 + "until you turn it on.")
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)

            Text("Everything else — language, style, the key itself — is under Settings, and the "
                 + "Help page answers the questions that come up.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { launchAtLogin = LaunchAtLogin.isEnabled }
    }
}

private struct NumberedLine: View {
    var number: Int
    var text: String
    init(_ number: Int, _ text: String) { self.number = number; self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(number)")
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 18, height: 18)
                .background(Circle().fill(accent.opacity(0.16)))
                .foregroundStyle(accent)
            Text(text).font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
