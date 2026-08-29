import AppKit
import AVFoundation
import SwiftUI

// Everything a new user needs, inside the app. Nobody should have to open a
// browser to find out why nothing happened when they pressed the key.

struct HelpPage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var selection: SectionSelection
    @EnvironmentObject var status: SystemStatus

    private var microphoneWord: String {
        switch status.microphone {
        case .authorized:    return "granted"
        case .denied:        return "denied"
        case .restricted:    return "restricted"
        case .notDetermined: return "never asked"
        @unknown default:    return "unknown"
        }
    }

    var body: some View {
        Page(title: "Help",
             subtitle: "How it works, what it costs, and what to do when it does not.") {

            Card(title: "How it works") {
                Step(number: 1, title: "Hold the key",
                     text: "Press and hold \(preferences.hotkey.spokenLabel) in any app. A small "
                         + "badge appears and the microphone starts.")
                Divider()
                Step(number: 2, title: "Speak",
                     text: "Talk normally. The bars in the badge move with your voice, so you can "
                         + "see that you are being heard.")
                Divider()
                Step(number: 3, title: "Let go",
                     text: "The recording is sent to OpenRouter, transcribed by the model you "
                         + "picked, copied to the clipboard, and — unless you turned that off — "
                         + "pasted at your cursor.")
                Divider()
                Text("Nothing is recorded unless the key is down. Let go, and the microphone stops.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Card(title: "The two permissions") {
                PermissionRow(
                    title: "Microphone",
                    granted: status.microphone == .authorized,
                    text: "Without it there is no audio at all. macOS asks once; if it was denied, "
                        + "only System Settings can turn it back on.",
                    action: "Open Microphone settings",
                    handler: Permissions.openMicrophoneSettings)
                Divider()
                PermissionRow(
                    title: "Accessibility",
                    granted: status.accessibility,
                    text: "Two jobs: seeing your key while another app is in front, and pressing "
                        + "Command-V for you afterwards. Without it, the hotkey stays silent — "
                        + "you can still dictate from the menu bar, and the text is copied instead "
                        + "of pasted.",
                    action: "Open Accessibility settings",
                    handler: Permissions.openAccessibilitySettings)
                Text("After adding OpenWhisper to the Accessibility list, no restart is needed — "
                     + "it starts listening within a couple of seconds.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("If the switch looks on but this page still says missing, the permission "
                     + "belongs to an older copy. macOS ties it to one exact build, so replacing "
                     + "the app — a new version, or a rebuild from source — invalidates it while "
                     + "leaving the switch looking untouched. Remove the entry with – and add the "
                     + "app again with +.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Card(title: "About the Fn key") {
                Text("Fn is the one key macOS keeps for itself. It is also the most comfortable "
                     + "push-to-talk key on a laptop, so OpenWhisper supports it — with one caveat.")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Text("macOS normally opens the emoji picker or switches keyboard language when Fn "
                     + "is pressed. Set that to “Do Nothing” or the panel appears every time you "
                     + "dictate.")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Text("System Settings → Keyboard → “Press 🌐 key to” → Do Nothing")
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                HStack {
                    Button("Open Keyboard settings") { Permissions.openKeyboardSettings() }
                        .controlSize(.small)
                    Button("Change my key") { selection.current = .settings }
                        .controlSize(.small)
                }
                Text("On some external keyboards Fn never reaches the Mac at all — it is handled "
                     + "inside the keyboard. If holding Fn does nothing, that is why; pick Right "
                     + "Command or another modifier instead.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Card(title: "The second pass") {
                Text("Off by default. Switched on on the Rewrite page, every transcript is sent "
                     + "to a model a second time with an instruction of your choosing — remove the "
                     + "filler words, fix the grammar, make it a message, or something you wrote "
                     + "yourself.")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Text("It is a separate request to a text model, so it can use a smaller and "
                     + "cheaper one than dictation does. If it fails for any reason, the plain "
                     + "transcript is used instead and the app says so — a failed rewrite never "
                     + "costs you your words.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The History page keeps both versions: expand an entry that says “rewritten” "
                     + "to see what the transcript looked like before.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open the Rewrite page") { selection.current = .rewrite }
                    .controlSize(.small)
            }

            Card(title: "What it costs") {
                Text("OpenWhisper is free. The transcription is not: OpenRouter bills your account "
                     + "per recording, and the amount depends on the model you picked.")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Text("A minute of speech is roughly two thousand audio tokens. With a small model "
                     + "that is a fraction of a cent; with a large one it can be a few cents. The "
                     + "second pass, if you use it, adds one small text request on top. Every "
                     + "transcript in the History page carries the exact figure OpenRouter charged.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("See models and prices") { selection.current = .openrouter }
                    .controlSize(.small)
            }

            Card(title: "Privacy") {
                Bullet("Audio is held in memory and sent to OpenRouter over HTTPS. It is never "
                     + "written to disk.")
                Bullet("Transcripts are stored on this Mac in Application Support, in plain JSON. "
                     + "You can turn that off in Settings.")
                Bullet("The API key lives in the macOS keychain.")
                Bullet("There is no telemetry, no analytics and no account. The only server this "
                     + "app talks to is openrouter.ai.")
                Bullet("What OpenRouter and the model provider do with a recording is governed by "
                     + "their own policies — worth a read if you dictate anything confidential.")
            }

            Card(title: "When something does not work") {
                Trouble(question: "Holding the key does nothing",
                        answer: "Check the three lights at the bottom of the sidebar. The usual "
                              + "cause is Accessibility: macOS drops the permission whenever the "
                              + "app is replaced by a new version. Remove OpenWhisper from the "
                              + "list with the minus button, add it again, and it works.")
                Trouble(question: "Text is copied but not inserted",
                        answer: "Same permission. Accessibility is what allows a synthetic "
                              + "Command-V. Some apps — Terminal in secure keyboard entry mode, "
                              + "certain password managers — refuse synthetic keystrokes entirely; "
                              + "paste by hand there.")
                Trouble(question: "The emoji picker appears when I dictate",
                        answer: "You are using Fn and macOS still has its own job for that key. "
                              + "Set “Press 🌐 key to” to “Do Nothing” in Keyboard settings.")
                Trouble(question: "The transcript is empty or in the wrong language",
                        answer: "Set the spoken language in Settings instead of leaving it on "
                              + "automatic — short recordings give a model very little to go on. "
                              + "If a model keeps returning nothing, try a different one.")
                Trouble(question: "It worked yesterday and stopped today",
                        answer: "macOS switches off a keyboard tap that ever responds too slowly. "
                              + "OpenWhisper watches for that and rebuilds the tap within two "
                              + "seconds, so this should heal itself — the sidebar light tells you "
                              + "whether it did.")
                Trouble(question: "“Out of credit”",
                        answer: "OpenRouter accounts are prepaid. Top up at openrouter.ai/credits; "
                              + "the OpenRouter page in this app shows what is left.")
            }

            Card(title: "Diagnostics") {
                Text("What the app asked macOS, and what macOS answered. Worth a look when a "
                     + "permission is switched on but nothing happens — and worth pasting into "
                     + "an issue.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                StatusRow(symbol: "hand.raised", label: "Accessibility",
                          value: status.accessibility ? "granted" : "missing",
                          color: status.accessibility ? accent : .orange)
                Divider()
                StatusRow(symbol: "keyboard", label: "Input monitoring",
                          value: Permissions.canListenToEvents ? "granted" : "missing",
                          color: Permissions.canListenToEvents ? accent : .orange)
                Divider()
                StatusRow(symbol: "mic", label: "Microphone",
                          value: microphoneWord,
                          color: status.microphone == .authorized ? accent : .orange)
                Divider()
                StatusRow(symbol: "bolt.horizontal", label: "Key tap",
                          value: status.hotkeyRunning ? "listening" : "not listening",
                          color: status.hotkeyRunning ? accent : .red)
                if let trouble = HotkeyMonitor.shared.lastError {
                    Text(trouble)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Button {
                        Clipboard.copy(Log.snapshot())
                    } label: { Label("Copy diagnostics", systemImage: "doc.on.doc") }
                        .controlSize(.small)
                    Button("Show the log") {
                        NSWorkspace.shared.activateFileViewerSelecting([Log.url])
                    }
                    .controlSize(.small)
                    Spacer()
                }
                Text("The log records permission states and errors only — never a transcript.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Card(title: "About") {
                StatusRow(symbol: "app.badge", label: "Version",
                          value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
                          color: nil)
                Divider()
                StatusRow(symbol: "cpu", label: "Transcription", value: "OpenRouter", color: nil)
                Divider()
                HStack {
                    Button("Project on GitHub") {
                        NSWorkspace.shared.open(
                            URL(string: "https://github.com/saschazesiger/OpenWhisper")!)
                    }
                    .controlSize(.small)
                    Button("Report a problem") {
                        NSWorkspace.shared.open(
                            URL(string: "https://github.com/saschazesiger/OpenWhisper/issues")!)
                    }
                    .controlSize(.small)
                    Spacer()
                }
            }
        }
    }
}

// ---------------------------------------------------------------- Pieces

private struct Step: View {
    var number: Int
    var title: String
    var text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(accent.opacity(0.16)))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

struct PermissionRow: View {
    var title: String
    var granted: Bool
    var text: String
    var action: String
    var handler: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 17))
                .foregroundStyle(granted ? accent : .orange)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Pill(text: granted ? "granted" : "missing", color: granted ? accent : .orange)
                }
                Text(text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action, action: handler)
                    .controlSize(.small)
                    .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct Bullet: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(Color.secondary.opacity(0.5))
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private struct Trouble: View {
    var question: String
    var answer: String
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(question).font(.system(size: 12.5, weight: .medium))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Text(answer)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 18)
            }
        }
    }
}
