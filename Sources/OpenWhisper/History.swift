import Foundation

// Every finished transcript, on disk, in plain JSON.
//
// The file sits in Application Support and nowhere else — no cloud, no
// analytics. Audio is never written to disk at all: it exists in memory for
// the seconds between speaking and the reply, and is dropped afterwards.

struct Entry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date
    var duration: TimeInterval
    var model: String
    var text: String
    var cost: Double?
    var audioTokens: Int?
    var outputTokens: Int?
    var language: String
    var style: String
    /// The transcript before the second pass. Nil when no rewrite ran, so
    /// history files written by earlier versions still decode.
    var rawText: String?
    var rewriteModel: String?
    var rewriteCost: Double?

    var wasRewritten: Bool { rawText != nil }

    /// `cost` is what the whole dictation came to. These two say how it
    /// split, so a total can never quietly leave one request out.
    var rewriteSpend: Double { rewriteCost ?? 0 }
    var dictationSpend: Double { max(0, (cost ?? 0) - rewriteSpend) }

    var words: Int {
        text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).count
    }

    /// Short model name for the list: the vendor prefix is noise once you
    /// have seen it twice.
    var shortModel: String {
        model.split(separator: "/").last.map(String.init) ?? model
    }
}

@MainActor
final class History: ObservableObject {
    static let shared = History()

    @Published private(set) var entries: [Entry] = []

    /// Enough to look back over months of daily use; old ones fall off the
    /// end so the file cannot grow without limit.
    private let maximum = 2_000

    private let url: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
            .appendingPathComponent("OpenWhisper", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("history.json")
    }()

    var fileURL: URL { url }

    private init() { if Demo.isOn { entries = Demo.entries } else { load() } }

    // ------------------------------------------------------------ totals

    var totalCost: Double { entries.compactMap(\.cost).reduce(0, +) }
    var totalRewriteCost: Double { entries.map(\.rewriteSpend).reduce(0, +) }
    var totalDictationCost: Double { entries.map(\.dictationSpend).reduce(0, +) }
    var totalDuration: TimeInterval { entries.map(\.duration).reduce(0, +) }
    var totalWords: Int { entries.map(\.words).reduce(0, +) }

    var today: [Entry] {
        let start = Calendar.current.startOfDay(for: Date())
        return entries.filter { $0.date >= start }
    }

    // ------------------------------------------------------------ editing

    func add(_ entry: Entry) {
        guard Preferences.shared.keepHistory else { return }
        entries.insert(entry, at: 0)
        if entries.count > maximum { entries.removeLast(entries.count - maximum) }
        save()
    }

    func delete(_ entry: Entry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    func search(_ query: String) -> [Entry] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return entries }
        return entries.filter {
            $0.text.lowercased().contains(needle) || $0.model.lowercased().contains(needle)
        }
    }

    // ------------------------------------------------------------ export

    /// A readable transcript log, one entry per block.
    func asText(_ list: [Entry]? = nil) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return (list ?? entries).map { entry in
            "\(formatter.string(from: entry.date))  ·  \(entry.duration.asDuration)  ·  "
            + "\(entry.model)\n\(entry.text)\n"
        }.joined(separator: "\n")
    }

    func asJSON(_ list: [Entry]? = nil) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(list ?? entries)) ?? Data()
    }

    // ------------------------------------------------------------ disk

    private func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = (try? decoder.decode([Entry].self, from: data)) ?? []
    }

    private func save() {
        guard !Demo.isOn else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entries) else { return }
        // Atomic: a crash mid-write must not leave half a history behind.
        try? data.write(to: url, options: .atomic)
    }
}
