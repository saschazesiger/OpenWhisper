import SwiftUI

// The second pass has its own page rather than a corner of Settings: it is a
// switch, an instruction, and a model, and hiding two of those behind the
// switch made the whole feature easy to walk past.

struct RewritePage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var selection: SectionSelection

    private func open() { selection.current = .openrouter }

    var body: some View {
        Page(title: "Rewrite",
             subtitle: "An optional second pass over every transcript — your instruction, "
                     + "your model. Off until you turn it on.") {

            Card {
                SettingRow(label: "Rewrite every transcript",
                           help: "After the transcript comes back, it is sent to a model once "
                               + "more with the instruction below, and what comes back is what "
                               + "lands in your document. If that second request fails, the plain "
                               + "transcript is used — the words are never lost.") {
                    Toggle("", isOn: $preferences.rewriteEnabled).labelsHidden()
                }
            }

            Card(title: "Instruction") {
                Picker("", selection: $preferences.rewritePreset) {
                    ForEach(RewritePreset.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 260, alignment: .leading)

                Text(preferences.rewritePreset.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                if preferences.rewritePreset == .custom {
                    customEditor
                } else {
                    presetPreview
                    sample
                }
            }

            Card(title: "Model") {
                StatusRow(symbol: "sparkles", label: "Doing the rewriting",
                          value: preferences.effectiveRewriteModelName, color: accent)
                Text(preferences.rewriteModel.isEmpty
                     ? "The same model that does the dictation. Rewriting only reads text, so a "
                       + "smaller and cheaper one usually does it just as well."
                     : "Chosen separately from the dictation model.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Choose it on the OpenRouter page") { open() }
                    .controlSize(.small)
            }

            Card(title: "What it costs") {
                Text("Two requests per dictation instead of one. A transcript is a few hundred "
                     + "tokens, so a small model adds a fraction of a cent; the History page "
                     + "counts both halves together and marks every rewritten entry, keeping the "
                     + "original underneath so you can see what changed.")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // ------------------------------------------------------------ pieces

    /// Presets are shown in full rather than hidden behind their name: this
    /// text is what a model is told about your words, and there is no good
    /// reason to keep it secret.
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

    private var sample: some View {
        let pair = preferences.rewritePreset.sample
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("FOR EXAMPLE")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 12) {
                sampleColumn("You say", pair.before, colour: .secondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 16)
                sampleColumn("You get", pair.after, colour: .primary)
            }
        }
    }

    private func sampleColumn(_ title: String, _ text: String, colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(colour)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var customEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextEditor(text: $preferences.rewriteCustomPrompt)
                .font(.system(size: 12))
                .frame(height: 100)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))

            if preferences.rewriteInstruction.isEmpty {
                Label("While this is empty, nothing is rewritten.",
                      systemImage: "exclamationmark.triangle.fill")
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
}

/// The line in Settings that leads to the page above, so the feature is
/// findable from both directions.
struct RewriteSummaryRow: View {
    @EnvironmentObject var preferences: Preferences
    var open: () -> Void

    var body: some View {
        SettingRow(label: "Rewrite transcripts",
                   help: preferences.rewriteEnabled
                       ? "On — “\(preferences.rewritePreset.label)”, using "
                         + "\(preferences.effectiveRewriteModelName)."
                       : "Off. A second pass can strip filler words, fix grammar, or follow an "
                         + "instruction you write yourself.") {
            HStack(spacing: 8) {
                Pill(text: preferences.rewriteEnabled ? "on" : "off",
                     color: preferences.rewriteEnabled ? accent : .secondary)
                Button("Open Rewrite", action: open)
                    .controlSize(.small)
            }
        }
    }
}
