import SwiftUI

// What was said, and whether everything is ready for the next sentence.

struct HomePage: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var history: History
    @EnvironmentObject var status: SystemStatus
    @EnvironmentObject var navigation: Navigation
    @State private var query = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Hero()
                Permissioning(onlyIfMissing: true)
                if !preferences.hasConnection {
                    Attention(symbol: "point.3.connected.trianglepath.dotted", title: tr("Not connected yet", "Noch nicht verbunden"),
                              text: tr("Enter the address of your LiteLLM server and a key.", "Trag die Adresse deines LiteLLM-Servers und einen Schlüssel ein.")) {
                        Button(tr("Set up connection", "Verbindung einrichten")) { navigation.section = .connection }.buttonStyle(.main)
                    }
                }
                ForEach(history.unsent) { UnsentRow(take: $0) }
                if history.entries.count > 1 { Numbers() }
                list
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 34)
            .padding(.top, 40)
            .padding(.bottom, 34)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var list: some View {
        if history.entries.isEmpty {
            VStack(spacing: 6) {
                Text(tr("Your dictations will appear here", "Hier erscheinen deine Diktate"))
                    .font(.system(size: 14, weight: .semibold))
                Text(preferences.keepHistory
                     ? tr("They stay on this Mac.", "Sie bleiben auf diesem Mac.")
                     : tr("The history is switched off in the settings.", "Der Verlauf ist in den Einstellungen ausgeschaltet."))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("Search your dictations", "Diktate durchsuchen"), text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel(tr("Clear search", "Suche leeren"))
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(Color.primary.opacity(0.055)))
            .padding(.top, 6)

            let days = grouped(history.search(query))
            if days.isEmpty {
                Text(tr("Nothing found", "Nichts gefunden")).font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
            }
            ForEach(days, id: \.name) { day in
                Text(day.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.top, 6).padding(.leading, 4)
                ForEach(day.entries) { EntryRow(entry: $0) }
            }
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
            let name = calendar.isDateInToday(entry.date) ? tr("Today", "Heute")
                : calendar.isDateInYesterday(entry.date) ? tr("Yesterday", "Gestern") : formatter.string(from: entry.date)
            if days.last?.name == name { days[days.count - 1].entries.append(entry) }
            else { days.append(Day(name: name, entries: [entry])) }
        }
        return days
    }
}

// ---------------------------------------------------------------- Hero

private struct Hero: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var dictation: Dictation

    var body: some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 11) {
                Text(tr("Speak. It's written.", "Sprich. Es steht schon da."))
                    .font(.system(size: 24, weight: .bold))
                HStack(spacing: 7) {
                    Text(tr("Hold", "Halte"))
                    DarkKey(preferences.hotkey.label)
                    Text(tr("and speak, in any app.", "und sprich, in jeder App."))
                }
                .font(.system(size: 13.5))
                Text(tr("Tap twice to keep both hands free. Escape discards.",
                        "Zweimal tippen für freie Hände. Escape verwirft."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.62))
            }
            Spacer(minLength: 0)
            Button { dictation.toggle(fromWindow: true) } label: {
                ZStack {
                    Circle().fill(.white.opacity(0.10))
                    Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1)
                    if dictation.phase.isListening {
                        WaveBars(source: .voice, count: 9, barWidth: 3.4, gap: 3, height: 34)
                    } else {
                        Image(systemName: "waveform").font(.system(size: 27, weight: .semibold)).foregroundStyle(Theme.voice)
                    }
                }
                .frame(width: 78, height: 78)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Start or finish dictation", "Diktat beginnen oder beenden"))
        }
        .foregroundStyle(.white)
        .padding(24)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.tile)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(RadialGradient(colors: [Theme.sky.opacity(0.30), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 330)))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom)))
                .shadow(color: Theme.indigo.opacity(0.35), radius: 16, y: 8)
        }
    }
}

private struct Numbers: View {
    @EnvironmentObject var history: History

    var body: some View {
        HStack(spacing: 12) {
            number(history.totalWords.formatted(), tr("words dictated", "Wörter diktiert"))
            if let pace = history.pace { number("\(pace)", tr("words a minute", "Wörter pro Minute")) }
            number(saved, tr("saved against typing", "gespart gegenüber Tippen"))
        }
    }

    private var saved: String {
        let minutes = history.minutesSaved
        return minutes < 90 ? "\(minutes) min" : String(format: "%.1f h", locale: .current, Double(minutes) / 60)
    }

    private func number(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tone.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.line.opacity(0.7), lineWidth: 1))
    }
}

// ---------------------------------------------------------------- Rows

private struct EntryRow: View {
    @EnvironmentObject var history: History
    var entry: Entry
    @State private var isHot = false
    @State private var isOpen = false
    @State private var showsRaw = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(showsRaw ? entry.rawText ?? entry.text : entry.text)
                .font(.system(size: 13.5))
                .lineSpacing(3)
                .lineLimit(isOpen ? nil : 4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Text(entry.date.formatted(date: .omitted, time: .shortened))
                if let app = entry.app { Text("·"); Text(app) }
                Text("·"); Text(tr("\(entry.words) words", entry.words == 1 ? "1 Wort" : "\(entry.words) Wörter"))
                Spacer()
                Group {
                    if entry.rawText != nil {
                        icon(showsRaw ? "sparkles" : "text.quote", showsRaw ? tr("Show cleaned text", "Bereinigten Text zeigen") : tr("Show wording", "Wortlaut zeigen")) {
                            withAnimation(Motion.soft) { showsRaw.toggle(); isOpen = true }
                        }
                    }
                    icon("trash", tr("Delete", "Löschen")) { withAnimation(Motion.soft) { history.delete(entry) } }
                    icon("doc.on.doc", tr("Copy", "Kopieren")) { Inserter.copy(showsRaw ? entry.rawText ?? entry.text : entry.text) }
                }
                // Always there for the keyboard and for VoiceOver.
                .opacity(isHot || isOpen ? 1 : 0.001)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .frame(height: 18)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Tone.card))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
            .strokeBorder(isHot ? Theme.violet.opacity(0.45) : Tone.line.opacity(0.6), lineWidth: 1))
        .onHover { isHot = $0 }
        .onTapGesture { withAnimation(Motion.soft) { isOpen.toggle() } }
        .contextMenu {
            Button(tr("Copy", "Kopieren")) { Inserter.copy(entry.text) }
            if let raw = entry.rawText { Button(tr("Copy wording", "Wortlaut kopieren")) { Inserter.copy(raw) } }
            Divider()
            Button(tr("Delete", "Löschen")) { history.delete(entry) }
        }
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12)).frame(width: 24, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A recording that could not be turned into text yet.
private struct UnsentRow: View {
    @EnvironmentObject var dictation: Dictation
    @EnvironmentObject var history: History
    var take: UnsentTake
    @State private var problem: String?

    var body: some View {
        Attention(symbol: "tray.and.arrow.up.fill", color: Theme.violet,
                  title: tr("A dictation is waiting", "Ein Diktat wartet noch"),
                  text: problem ?? tr("\(take.duration.asDuration), \(when). It could not be sent, but it is saved.",
                                      "\(take.duration.asDuration), \(when). Es konnte nicht gesendet werden, ist aber gesichert.")) {
            if dictation.resending.contains(take.id) {
                ProgressView().controlSize(.small)
                Text(tr("Sending …", "Wird gesendet …")).font(.system(size: 12.5)).foregroundStyle(.secondary)
            } else {
                Button(tr("Send again and copy", "Nochmal senden und kopieren")) {
                    Task {
                        if let failure = await dictation.resend(take) { problem = FailureText(failure).title + ". " + FailureText(failure).detail }
                    }
                }
                .buttonStyle(.main)
                Button(tr("Discard", "Verwerfen")) { withAnimation(Motion.soft) { history.discard(take) } }.buttonStyle(.quiet)
            }
        }
    }

    private var when: String { take.date.formatted(date: .abbreviated, time: .shortened) }
}
