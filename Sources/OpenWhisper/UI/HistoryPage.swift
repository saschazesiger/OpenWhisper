import SwiftUI

// What was said, newest first. Above it only what is missing or waiting.

struct HistoryPage: View {
    @EnvironmentObject var history: History
    @State private var query = ""

    var body: some View {
        if history.entries.isEmpty {
            // Fills the page, and scrolls when many recordings are waiting.
            GeometryReader { page in
                ScrollView {
                    VStack(spacing: 0) {
                        Notices().frame(maxWidth: 560)
                        HowTo(size: 17)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(24)
                    .frame(minHeight: page.size.height)
                }
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    Notices()
                    if isSearchable {
                        TextField(tr("Search", "Suchen"), text: $query)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.large)
                    }
                    days
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var isSearchable: Bool { history.entries.count > 8 }

    @ViewBuilder
    private var days: some View {
        let days = grouped(isSearchable ? history.search(query) : history.entries)
        if days.isEmpty {
            Text(tr("Nothing found", "Nichts gefunden")).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 40)
        }
        ForEach(days, id: \.name) { day in
            HStack(spacing: 12) {
                Text(day.name).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                VStack { Divider() }
            }
            .padding(.top, 4)
            ForEach(day.entries) { EntryRow(entry: $0) }
        }
    }

    private struct Day { var name: String; var entries: [Entry] }

    private func grouped(_ entries: [Entry]) -> [Day] {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Interface.isGerman ? "de_CH" : "en_US")
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMMyyyy")
        var days: [Day] = []
        for entry in entries {
            let name: String
            if calendar.isDateInToday(entry.date) { name = tr("Today", "Heute") }
            else if calendar.isDateInYesterday(entry.date) { name = tr("Yesterday", "Gestern") }
            else { name = formatter.string(from: entry.date) }
            if days.last?.name == name { days[days.count - 1].entries.append(entry) }
            else { days.append(Day(name: name, entries: [entry])) }
        }
        return days
    }
}

// ---------------------------------------------------------------- What is missing

private struct Notices: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var history: History
    @EnvironmentObject var status: SystemStatus

    var body: some View {
        if hasAny {
            VStack(alignment: .leading, spacing: 16) {
                if !preferences.hasConnection {
                    Notice(text: tr("Not connected yet.", "Noch nicht verbunden.")) {
                        Button(tr("Connect", "Verbinden")) { MainWindow.shared.connect() }
                    }
                }
                if status.microphone != .authorized { MicrophonePermission() }
                if status.control != .granted { AccessibilityPermission() }
                if preferences.hotkeyPaused {
                    Notice(text: tr("The key is paused.", "Die Taste ist pausiert.")) {
                        Button(tr("Resume", "Fortsetzen")) { preferences.hotkeyPaused = false }
                    }
                }
                ForEach(history.unsent) { UnsentRow(take: $0) }
            }
            .padding(.bottom, 8)
        }
    }

    private var hasAny: Bool {
        !preferences.hasConnection || !status.allGranted || preferences.hotkeyPaused || !history.unsent.isEmpty
    }
}

/// A recording that could not be turned into text yet.
private struct UnsentRow: View {
    @EnvironmentObject var dictation: Dictation
    @EnvironmentObject var history: History
    var take: UnsentTake
    @State private var problem: String?

    var body: some View {
        Notice(text: problem ?? waiting) {
            if dictation.resending.contains(take.id) {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(tr("Sending", "Wird gesendet"))
            } else {
                Button(tr("Discard", "Verwerfen")) { history.discard(take) }.buttonStyle(.quiet)
                Button(tr("Send and copy", "Senden und kopieren")) { send() }
            }
        }
    }

    private var waiting: String {
        let when = take.date.formatted(date: .abbreviated, time: .shortened)
        return tr("A dictation could not be sent (\(when), \(take.duration.asDuration)). It is saved.",
                  "Ein Diktat konnte nicht gesendet werden (\(when), \(take.duration.asDuration)). Es ist gesichert.")
    }

    private func send() {
        Task {
            guard let failure = await dictation.resend(take) else {
                announce(tr("Copied", "Kopiert"))
                return
            }
            let text = FailureText(failure)
            problem = text.title + ". " + text.detail
            announce(text.title)
        }
    }
}

// ---------------------------------------------------------------- One dictation

private struct EntryRow: View {
    @EnvironmentObject var history: History
    var entry: Entry
    @State private var isHot = false
    @State private var isOpen = false
    @State private var showsWording = false
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(shown)
                .font(.system(size: 14))
                .lineSpacing(3)
                .lineLimit(isOpen ? nil : 4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 14) {
                Text(origin).foregroundStyle(.secondary)
                Spacer()
                Group {
                    if entry.rawText != nil {
                        Button(showsWording ? tr("Text", "Text") : tr("Wording", "Wortlaut")) {
                            showsWording.toggle()
                            isOpen = true
                        }
                        .help(showsWording ? tr("Show the finished text", "Fertigen Text zeigen") : tr("Show every word as it was said", "Zeigen, was wörtlich gesagt wurde"))
                    }
                    Button(tr("Delete", "Löschen")) { withAnimation(Motion.fade) { history.delete(entry) } }
                    Button(isCopied ? tr("Copied", "Kopiert") : tr("Copy", "Kopieren")) { copy() }
                }
                .buttonStyle(.quiet)
                // Always there for the keyboard and for VoiceOver.
                .opacity(isHot || isOpen || isCopied ? 1 : 0.001)
            }
            .font(.system(size: 12))
        }
        .contentShape(Rectangle())
        .onHover { isHot = $0 }
        .onTapGesture { isOpen.toggle() }
        .contextMenu {
            Button(tr("Copy", "Kopieren")) { Inserter.copy(entry.text) }
            if let raw = entry.rawText { Button(tr("Copy wording", "Wortlaut kopieren")) { Inserter.copy(raw) } }
            Divider()
            Button(tr("Delete", "Löschen")) { history.delete(entry) }
        }
    }

    private var shown: String { showsWording ? entry.rawText ?? entry.text : entry.text }

    private var origin: String {
        let time = entry.date.formatted(date: .omitted, time: .shortened)
        return entry.app.map { time + " · " + $0 } ?? time
    }

    private func copy() {
        Inserter.copy(shown)
        isCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { isCopied = false }
    }
}
