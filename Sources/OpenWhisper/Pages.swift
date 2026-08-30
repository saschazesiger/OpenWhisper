import AppKit
import AVFoundation
import SwiftUI

// ================================================================ Overview

struct OverviewPage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var dictation: Dictation
    @EnvironmentObject var history: History
    @EnvironmentObject var account: AccountStatus
    @EnvironmentObject var selection: SectionSelection
    @EnvironmentObject var status: SystemStatus

    var body: some View {
        Page(title: "Overview",
             subtitle: "Hold the key, speak, let go. The text is on the clipboard before you look up.") {

            // Said before the first attempt fails, not after: without this
            // permission the key is simply dead, and nothing on screen would
            // otherwise explain why.
            if !status.accessibility {
                BlockerCard(blocker: .accessibilityMissing)
            } else if status.microphone != .authorized {
                BlockerCard(blocker: .microphoneDenied)
            } else if let blocker = dictation.blocker {
                BlockerCard(blocker: blocker)
            }

            Card {
                HStack(alignment: .center, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(headline)
                            .font(.system(size: 17, weight: .semibold))
                        HStack(spacing: 8) {
                            Text("Hold").font(.system(size: 13)).foregroundStyle(.secondary)
                            KeyCap(text: preferences.hotkey.label, size: 14)
                            Text("anywhere on the Mac.")
                                .font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 10) {
                            Button {
                                dictation.toggleManually()
                            } label: {
                                Label(dictation.state.isRecording ? "Stop and transcribe" : "Start without the key",
                                      systemImage: dictation.state.isRecording ? "stop.fill" : "mic.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(dictation.state.isWorking)

                            Button("Change the key") { selection.current = .settings }
                                .buttonStyle(.bordered)
                        }
                        .padding(.top, 2)
                    }
                    Spacer(minLength: 0)
                    StateBadge()
                }
            }

            if !dictation.lastText.isEmpty {
                Card(title: "Last transcript") {
                    Text(dictation.lastText)
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button {
                            Clipboard.copy(dictation.lastText)
                        } label: { Label("Copy again", systemImage: "doc.on.doc") }
                            .controlSize(.small)
                        Spacer()
                        Button("Open history") { selection.current = .history }
                            .controlSize(.small)
                    }
                }
            }

            HStack(alignment: .top, spacing: 14) {
                Card(title: "Today") {
                    StatusRow(symbol: "waveform", label: "Transcripts",
                              value: "\(history.today.count)", color: nil)
                    Divider()
                    StatusRow(symbol: "text.alignleft", label: "Words",
                              value: "\(history.today.map(\.words).reduce(0, +))", color: nil)
                    Divider()
                    StatusRow(symbol: "dollarsign.circle", label: "Spent",
                              value: todaySpend.total.asCost, color: nil)
                    // Both requests, always. A total that counted only the
                    // dictation would be wrong on every rewritten transcript.
                    if todaySpend.rewriting > 0 {
                        Text("dictation \(todaySpend.dictation.asCost)  ·  "
                             + "rewriting \(todaySpend.rewriting.asCost)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                Card(title: "Setup") {
                    StatusRow(symbol: "sparkles", label: "Dictation model",
                              value: preferences.hasModel
                                  ? (preferences.modelName.isEmpty ? preferences.model : preferences.modelName)
                                  : "not chosen",
                              color: preferences.hasModel ? accent : .red)
                    Divider()
                    StatusRow(symbol: "key", label: "API key",
                              value: preferences.hasKey ? "stored" : "missing",
                              color: preferences.hasKey ? accent : .red)
                    Divider()
                    StatusRow(symbol: "creditcard", label: "OpenRouter",
                              value: creditLine, color: nil, busy: account.isChecking)
                    Divider()
                    StatusRow(symbol: "wand.and.stars", label: "Rewrite",
                              value: preferences.rewriteEnabled
                                  ? preferences.rewritePreset.label : "off",
                              color: preferences.rewriteEnabled ? accent : nil)
                }
            }

            if !history.entries.isEmpty {
                Card(title: "Recent") {
                    ForEach(history.entries.prefix(3)) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.text)
                                .font(.system(size: 12))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Text(entry.date, style: .time)
                                Text("·")
                                Text(entry.duration.asDuration)
                                Text("·")
                                Text(entry.shortModel)
                                if let cost = entry.cost { Text("·"); Text(cost.asCost) }
                            }
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if entry.id != history.entries.prefix(3).last?.id { Divider() }
                    }
                    Button("See all \(history.entries.count)") { selection.current = .history }
                        .controlSize(.small)
                        .padding(.top, 2)
                }
            }
        }
    }

    private var headline: String {
        switch dictation.state {
        case .recording:          return "Listening…"
        case .transcribing:       return "Transcribing…"
        case .polishing:          return "Rewriting…"
        case .done(let message):  return message.prefix(1).uppercased() + message.dropFirst()
        case .failed(let message): return message
        case .idle:               return "Ready when you are"
        }
    }

    /// Everything spent today, and how it split between the two requests.
    private var todaySpend: (total: Double, dictation: Double, rewriting: Double) {
        let today = history.today
        return (today.compactMap(\.cost).reduce(0, +),
                today.map(\.dictationSpend).reduce(0, +),
                today.map(\.rewriteSpend).reduce(0, +))
    }

    private var creditLine: String {
        guard preferences.hasKey else { return "no key" }
        guard let info = account.info else { return account.error == nil ? "—" : "unreachable" }
        if let remaining = info.remaining { return "\(remaining.asCost) left" }
        return "\(info.usage.asCost) used"
    }
}

/// The round state light next to the hero text.
private struct StateBadge: View {
    @EnvironmentObject var dictation: Dictation

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.14))
                .frame(width: 76, height: 76)
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(color)
        }
        .animation(.easeOut(duration: 0.2), value: dictation.state)
    }

    private var color: Color {
        switch dictation.state {
        case .recording:    return recordingRed
        case .transcribing, .polishing: return accent
        case .failed:       return .orange
        default:            return accent
        }
    }

    private var symbol: String {
        switch dictation.state {
        case .recording:    return "waveform"
        case .transcribing: return "arrow.triangle.2.circlepath"
        case .polishing:    return "sparkles"
        case .failed:       return "exclamationmark.triangle"
        case .done:         return "checkmark"
        case .idle:         return "mic"
        }
    }
}

/// Shown when a recording could not start. Every case has one button that
/// leads straight to the fix.
struct BlockerCard: View {
    @EnvironmentObject var selection: SectionSelection
    @EnvironmentObject var status: SystemStatus
    var blocker: Dictation.Blocker
    @State private var problem: String?

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 20)).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action) { act() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .padding(.top, 3)
                    if let problem {
                        Text(problem)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var title: String {
        switch blocker {
        case .notConfigured:        return "Setup is not finished"
        case .microphoneDenied:     return "OpenWhisper cannot hear the microphone"
        case .accessibilityMissing: return "The hotkey needs Accessibility permission"
        }
    }

    private var detail: String {
        switch blocker {
        case .notConfigured:
            return "An OpenRouter key and a model are needed before the first word."
        case .microphoneDenied:
            // Never asked and refused are different problems with different
            // fixes: one needs a dialog, the other needs System Settings.
            return status.microphone == .notDetermined
                ? "macOS has not asked you yet. One click and it will."
                : "Allow the microphone under Privacy & Security → Microphone, then hold the key again."
        case .accessibilityMissing:
            return "Without it the hotkey cannot see your key at all, and transcripts can only be "
                 + "copied instead of inserted. Add OpenWhisper under Privacy & Security → "
                 + "Accessibility; the app notices within two seconds.\n\n"
                 + "If the switch there already looks on, it belongs to an older copy of the app: "
                 + "macOS ties this permission to one exact build, and a new version is a new "
                 + "build. Select OpenWhisper, press –, then + and pick it again from "
                 + "Applications."
        }
    }

    private var action: String {
        switch blocker {
        case .notConfigured:
            return "Open setup"
        case .microphoneDenied:
            return status.microphone == .notDetermined ? "Ask for microphone access"
                                                       : "Open Microphone settings"
        case .accessibilityMissing:
            return "Open Accessibility settings"
        }
    }

    private func act() {
        switch blocker {
        case .notConfigured:
            MainWindow.shared.startSetup()
        case .microphoneDenied:
            guard status.microphone == .notDetermined else {
                Permissions.openMicrophoneSettings()
                return
            }
            Task {
                if case .blocked(let why) = await Permissions.askForMicrophone() { problem = why }
                status.refresh()
            }
        case .accessibilityMissing:
            // The dialog first: it is what puts the app into the list.
            Permissions.requestAccessibility()
            Permissions.openAccessibilitySettings()
        }
    }
}

// ================================================================ History

struct HistoryPage: View {
    @EnvironmentObject var history: History
    @State private var query = ""
    @State private var selected: Entry?
    @State private var confirmClear = false

    /// The screenshot tool opens the rewritten entry, so the documentation
    /// shows what the second pass did rather than just claiming it.
    private var initialSelection: Entry? { Demo.isOn ? history.entries.first(where: \.wasRewritten) : nil }

    private var results: [Entry] { history.search(query) }

    var body: some View {
        Page(title: "History",
             subtitle: "Every transcript, with what it cost. Stored on this Mac only.") {

            HStack(spacing: 14) {
                Stat(label: "Transcripts", value: "\(history.entries.count)")
                Stat(label: "Words", value: "\(history.totalWords)")
                Stat(label: "Recorded", value: history.totalDuration.asDuration)
                Stat(label: "Spent", value: history.totalCost.asCost,
                     detail: history.totalRewriteCost > 0
                         ? "\(history.totalDictationCost.asCost) + \(history.totalRewriteCost.asCost) rewriting"
                         : nil)
            }

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("Search transcripts", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))

                Menu {
                    Button("Export as text…") { export(asJSON: false) }
                    Button("Export as JSON…") { export(asJSON: true) }
                    Divider()
                    Button("Show the file in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([history.fileURL])
                    }
                    Divider()
                    Button("Delete all…", role: .destructive) { confirmClear = true }
                } label: {
                    Label("Manage", systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if results.isEmpty {
                Card {
                    VStack(spacing: 8) {
                        Image(systemName: history.entries.isEmpty ? "waveform" : "magnifyingglass")
                            .font(.system(size: 26)).foregroundStyle(.secondary)
                        Text(history.entries.isEmpty
                             ? "Nothing dictated yet."
                             : "Nothing matches “\(query)”.")
                            .font(.system(size: 13))
                        if history.entries.isEmpty {
                            Text("Hold your key anywhere and say a sentence.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                }
            } else {
                Card {
                    ForEach(results) { entry in
                        HistoryRow(entry: entry, expanded: selected?.id == entry.id) {
                            selected = selected?.id == entry.id ? nil : entry
                        }
                        if entry.id != results.last?.id { Divider() }
                    }
                }
            }
        }
        .onAppear { if selected == nil { selected = initialSelection } }
        .alert("Delete the whole history?", isPresented: $confirmClear) {
            Button("Delete", role: .destructive) { history.clear() }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("\(history.entries.count) transcripts will be removed from this Mac. "
                 + "This cannot be undone.")
        }
    }

    private func export(asJSON json: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = json ? "openwhisper-history.json" : "openwhisper-history.txt"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = json ? history.asJSON(results) : Data(history.asText(results).utf8)
        try? data.write(to: url)
    }
}

private struct Stat: View {
    var label: String
    var value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 19, weight: .semibold))
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
            if let detail {
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

private struct HistoryRow: View {
    @EnvironmentObject var history: History
    var entry: Entry
    var expanded: Bool
    var toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.text)
                .font(.system(size: 12.5))
                .lineLimit(expanded ? nil : 2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            // The original is kept for exactly this: seeing what the second
            // pass did to your words.
            if expanded, entry.rewriteSpend > 0, let cost = entry.cost {
                Text("\(cost.asCost) in total — \(entry.dictationSpend.asCost) to write it down, "
                     + "\(entry.rewriteSpend.asCost) to rewrite it"
                     + (entry.rewriteModel.map { " with \($0)" } ?? ""))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if expanded, let raw = entry.rawText {
                VStack(alignment: .leading, spacing: 4) {
                    Text("BEFORE THE REWRITE")
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                    Text(raw)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            }

            HStack(spacing: 8) {
                Text(entry.date, format: .dateTime.day().month().hour().minute())
                Text("·")
                Text(entry.duration.asDuration)
                Text("·")
                Text("\(entry.words) words")
                Text("·")
                Text(entry.shortModel)
                if let cost = entry.cost { Text("·"); Text(cost.asCost) }
                if entry.wasRewritten { Pill(text: "rewritten", color: accent) }
                Spacer(minLength: 6)

                Button { Clipboard.copy(entry.text) } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless).help("Copy")
                Button(action: toggle) {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.borderless).help(expanded ? "Collapse" : "Show all")
                Button { history.delete(entry) } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless).help("Delete")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: toggle)
    }
}

// ================================================================ OpenRouter

struct OpenRouterPage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var catalog: ModelCatalog
    @EnvironmentObject var account: AccountStatus
    @EnvironmentObject var selection: SectionSelection
    @State private var draftKey = ""
    @State private var editingKey = false
    @State private var notice: Notice?

    var body: some View {
        Page(title: "OpenRouter",
             subtitle: "Your account, and both models. Everything to do with choosing a model "
                     + "lives here rather than being spread over the app.") {

            if let notice { NoticeBar(notice: notice) }

            Card(title: "API key") {
                if preferences.hasKey, !editingKey {
                    StatusRow(symbol: "key.fill", label: "Key",
                              value: masked(preferences.apiKey), color: accent)
                    Divider()
                    StatusRow(symbol: "person.crop.circle", label: "Account",
                              value: account.info?.label ?? (account.error == nil ? "—" : "unreachable"),
                              color: nil, busy: account.isChecking)
                    Divider()
                    StatusRow(symbol: "creditcard", label: "Credit",
                              value: creditLine, color: nil, busy: account.isChecking)
                    if let error = account.error {
                        Text(error).font(.system(size: 11)).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button("Replace key") { draftKey = ""; editingKey = true }
                            .controlSize(.small)
                        Button("Check again") { Task { await account.refresh() } }
                            .controlSize(.small)
                        Spacer()
                        Button("Top up credit") {
                            NSWorkspace.shared.open(URL(string: "https://openrouter.ai/credits")!)
                        }
                        .controlSize(.small)
                    }
                    .padding(.top, 2)
                } else {
                    Text("Create a key at openrouter.ai/keys and paste it here. It is stored in your "
                         + "macOS keychain and sent to nobody but OpenRouter.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        SecureField("sk-or-v1-…", text: $draftKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit { saveKey() }
                        Button("Save", action: saveKey)
                            .buttonStyle(.borderedProminent)
                            .disabled(draftKey.trimmingCharacters(in: .whitespaces).count < 8)
                        if editingKey {
                            Button("Cancel") { editingKey = false }
                        }
                    }
                    Button("Open openrouter.ai/keys") {
                        NSWorkspace.shared.open(URL(string: "https://openrouter.ai/keys")!)
                    }
                    .controlSize(.small)
                }
            }

            Card(title: "Model for dictation") {
                if preferences.hasModel {
                    StatusRow(symbol: "sparkles", label: "In use",
                              value: preferences.modelName.isEmpty ? preferences.model : preferences.modelName,
                              color: accent)
                    Text(preferences.model)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Divider()
                } else {
                    Text("No model chosen yet. Pick one below — OpenWhisper never picks for you, "
                         + "because the choice decides both the bill and the accuracy.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ModelPicker(purpose: .dictation,
                            selection: $preferences.model,
                            selectionName: $preferences.modelName,
                            height: 320)
            }

            Card(title: "Model for rewriting") {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: preferences.rewriteEnabled ? "wand.and.stars" : "wand.and.stars.inverse")
                        .font(.system(size: 13))
                        .foregroundStyle(preferences.rewriteEnabled ? accent : .secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(preferences.rewriteEnabled
                             ? "Used after every transcript, because the second pass is on."
                             : "Only used once the second pass is switched on.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(preferences.rewriteEnabled
                               ? "Change what it is told" : "Set up the second pass") {
                            selection.current = .rewrite
                        }
                        .controlSize(.small)
                    }
                    Spacer(minLength: 0)
                }

                ModelPicker(purpose: .rewrite,
                            selection: $preferences.rewriteModel,
                            selectionName: $preferences.rewriteModelName,
                            allowsInherit: true,
                            height: 280)
            }
        }
        .task { await account.refresh() }
    }

    private var creditLine: String {
        guard let info = account.info else { return "—" }
        if let remaining = info.remaining {
            return "\(remaining.asCost) of \((info.limit ?? 0).asCost) left"
        }
        return "\(info.usage.asCost) used"
    }

    private func masked(_ key: String) -> String {
        guard key.count > 12 else { return "stored" }
        return key.prefix(8) + "…" + key.suffix(4)
    }

    private func saveKey() {
        let key = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        preferences.apiKey = key
        draftKey = ""
        editingKey = false
        Task {
            await account.refresh()
            notice = account.error == nil
                ? Notice(kind: .success, text: "Key saved and accepted by OpenRouter.")
                : Notice(kind: .error, text: account.error ?? "")
        }
    }
}

// ================================================================ Settings

struct SettingsPage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var selection: SectionSelection
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var notice: Notice?

    var body: some View {
        Page(title: "Settings",
             subtitle: "The key you hold, the words you get back, and what happens to them.") {

            if let notice { NoticeBar(notice: notice) }

            Card(title: "Push-to-talk key") {
                HotkeyField()
                Divider()
                SettingRow(label: "Pause the hotkey",
                           help: "Stops OpenWhisper from listening to the keyboard at all. "
                               + "Handy for a screen share or a game.") {
                    Toggle("", isOn: $preferences.hotkeyPaused).labelsHidden()
                }
                Divider()
                SettingRow(label: "Stop recording after",
                           help: "A safety net for a key that gets stuck.") {
                    Picker("", selection: $preferences.maxSeconds) {
                        Text("1 minute").tag(60.0)
                        Text("3 minutes").tag(180.0)
                        Text("5 minutes").tag(300.0)
                        Text("10 minutes").tag(600.0)
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }
            }

            Card(title: "Transcript") {
                SettingRow(label: "Spoken language",
                           help: "Naming the language helps on short recordings and with names.") {
                    Picker("", selection: $preferences.language) {
                        ForEach(SpokenLanguage.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }
                Divider()
                SettingRow(label: "Style", help: preferences.style.help) {
                    Picker("", selection: $preferences.style) {
                        ForEach(TranscriptStyle.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
            }

            Card(title: "Second pass") {
                RewriteSummaryRow { selection.current = .rewrite }
            }

            Card(title: "After transcribing") {
                SettingRow(label: "Insert at the cursor",
                           help: "Presses Command-V for you. Needs Accessibility permission. "
                               + "With this off, the text is only copied.") {
                    Toggle("", isOn: $preferences.autoPaste).labelsHidden()
                }
                Divider()
                SettingRow(label: "Put the old clipboard back",
                           help: "Restores whatever you had copied a second after pasting.") {
                    Toggle("", isOn: $preferences.restoreClipboard).labelsHidden()
                }
                .disabled(!preferences.autoPaste)
                Divider()
                SettingRow(label: "Sounds", help: "A short tick when recording starts and stops.") {
                    Toggle("", isOn: $preferences.playSounds).labelsHidden()
                }
                Divider()
                SettingRow(label: "Recording indicator",
                           help: "A small badge that shows the microphone is live.") {
                    Toggle("", isOn: $preferences.showIndicator).labelsHidden()
                }
                if preferences.showIndicator {
                    SettingRow(label: "Indicator position", help: nil) {
                        Picker("", selection: $preferences.indicatorPosition) {
                            ForEach(IndicatorPosition.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                    }
                }
            }

            Card(title: "General") {
                SettingRow(label: "Start with the Mac", help: "Adds OpenWhisper to your login items.") {
                    Toggle("", isOn: Binding(
                        get: { launchAtLogin },
                        set: { value in
                            launchAtLogin = value
                            if let error = LaunchAtLogin.set(value) {
                                launchAtLogin = LaunchAtLogin.isEnabled
                                notice = Notice(kind: .error, text: error)
                            }
                        })).labelsHidden()
                }
                Divider()
                SettingRow(label: "Keep a history",
                           help: "Transcripts are saved to this Mac. Turn off to keep nothing.") {
                    Toggle("", isOn: $preferences.keepHistory).labelsHidden()
                }
                Divider()
                SettingRow(label: "Permissions",
                           help: "Microphone to hear you, Accessibility for the hotkey and pasting.") {
                    HStack(spacing: 8) {
                        Button("Microphone") { Permissions.openMicrophoneSettings() }
                            .controlSize(.small)
                        Button("Accessibility") { Permissions.openAccessibilitySettings() }
                            .controlSize(.small)
                    }
                }
                Divider()
                HStack {
                    Button("Run setup again") { MainWindow.shared.startSetup() }
                        .controlSize(.small)
                    Spacer()
                    Button("Quit OpenWhisper") { NSApp.terminate(nil) }
                        .controlSize(.small)
                }
            }
        }
        .onAppear { launchAtLogin = LaunchAtLogin.isEnabled }
    }
}
