import SwiftUI

/// The settings for the second pass: whether it runs, what it is told, and
/// which model does it.
struct RewriteCard: View {
    @EnvironmentObject var preferences: Preferences
    @State private var choosingModel = false

    var body: some View {
        Card(title: "Rewrite") {
            SettingRow(label: "Rewrite every transcript",
                       help: "A second request, text only. The transcript goes to a model with the "
                           + "instruction below, and what comes back is what lands in your "
                           + "document. If that request fails, the plain transcript is used — the "
                           + "words are never lost.") {
                Toggle("", isOn: $preferences.rewriteEnabled).labelsHidden()
            }

            if preferences.rewriteEnabled {
                Divider()

                SettingRow(label: "Instruction", help: preferences.rewritePreset.summary) {
                    Picker("", selection: $preferences.rewritePreset) {
                        ForEach(RewritePreset.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }

                if preferences.rewritePreset == .custom {
                    customEditor
                } else {
                    presetPreview
                }

                Divider()

                SettingRow(label: "Model",
                           help: "Rewriting is a text job, so it can use a smaller and cheaper "
                               + "model than dictation. Leave it on the transcription model if you "
                               + "would rather not think about it.") {
                    Button(preferences.rewriteModel.isEmpty
                           ? "Same as transcription"
                           : preferences.effectiveRewriteModelName) {
                        choosingModel = true
                    }
                    .lineLimit(1)
                    .frame(maxWidth: 220)
                }

                Text("Two requests per dictation instead of one. A transcript is a few hundred "
                     + "tokens, so a small model adds a fraction of a cent — the History page "
                     + "counts both halves.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $choosingModel) { modelSheet }
    }

    // ------------------------------------------------------------ pieces

    /// Presets are shown in full rather than hidden behind their name: this
    /// text is what a model is told about the user's words, and there is no
    /// good reason to keep it secret.
    private var presetPreview: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(preferences.rewritePreset.instruction)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))

            Button("Start from this and write my own") {
                preferences.rewriteCustomPrompt = preferences.rewritePreset.instruction
                preferences.rewritePreset = .custom
            }
            .controlSize(.small)
        }
    }

    private var customEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextEditor(text: $preferences.rewriteCustomPrompt)
                .font(.system(size: 12))
                .frame(height: 92)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))

            if preferences.rewriteInstruction.isEmpty {
                Label("While this is empty, nothing is rewritten.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            } else {
                Text("Write it as an order — “Remove every filler word” works better than “maybe "
                     + "tidy this up a bit”. The model is told never to answer the transcript or "
                     + "add anything that was not said.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var modelSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Model for the second pass").font(.system(size: 15, weight: .semibold))
                Text("Any model that handles text. The small, quick ones are usually all this "
                     + "needs.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            ModelPicker(purpose: .rewrite,
                        selection: $preferences.rewriteModel,
                        selectionName: $preferences.rewriteModelName,
                        allowsInherit: true,
                        height: 320)

            HStack {
                Spacer()
                Button("Done") { choosingModel = false }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .tint(accent)
    }
}
