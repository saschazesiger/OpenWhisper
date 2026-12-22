import Foundation

// Every finished dictation, on disk, in plain JSON.
//
// The file sits in Application Support and nowhere else. Audio is not kept,
// with one exception: when a dictation could not be turned into text, its
// recording is saved, so that nothing has to be said twice.

struct Entry: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date
    var duration: TimeInterval
    var text: String
    /// Word for word, when that differs from the text. The name is the one
    /// version 1 used, so its history still opens.
    var rawText: String?
    /// The app the text went to.
    var app: String?

    var words: Int { Words.count(text) }
}

/// A recording that never became text.
struct UnsentTake: Identifiable, Equatable {
    var url: URL
    var date: Date
    var duration: TimeInterval
    var id: String { url.lastPathComponent }
}

enum AppFolder {
    static let url: URL = {
        let base = ProcessInfo.processInfo.environment["OPENWHISPER_DATA"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("OpenWhisper", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
}

@MainActor
final class History: ObservableObject {
    static let shared = History()

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var unsent: [UnsentTake] = []

    /// Months of daily use. Older ones fall off the end.
    private let maximum = 3_000

    private let url = AppFolder.url.appendingPathComponent("history.json")
    private let unsentFolder = AppFolder.url.appendingPathComponent("Unsent", isDirectory: true)
    /// Writing happens in the background, one file after the other.
    private let disk = DispatchQueue(label: "openwhisper.history", qos: .utility)

    private init() {
        if Demo.isOn {
            entries = Demo.entries
        } else {
            load()
            loadUnsent()
        }
    }

    /// Other entries for the screenshots.
    func pose(_ entries: [Entry]) { if Demo.isOn { self.entries = entries } }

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
        unsent.forEach(discard)
        let files = (try? FileManager.default.contentsOfDirectory(at: AppFolder.url, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("history-unreadable-") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func search(_ query: String) -> [Entry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return entries }
        return entries.filter {
            $0.text.localizedCaseInsensitiveContains(query) || $0.app?.localizedCaseInsensitiveContains(query) == true
        }
    }

    // ------------------------------------------------------------ unsent

    func keep(pcm: Data) -> UnsentTake? {
        guard !Demo.isOn, pcm.count > GeminiLive.sampleRate / 2 else { return nil }
        try? FileManager.default.createDirectory(at: unsentFolder, withIntermediateDirectories: true)
        let date = Date()
        var stamp = Int(date.timeIntervalSince1970 * 1_000)
        while FileManager.default.fileExists(atPath: unsentFolder.appendingPathComponent("\(stamp).pcm").path) { stamp += 1 }
        let file = unsentFolder.appendingPathComponent("\(stamp).pcm")
        guard (try? pcm.write(to: file, options: .atomic)) != nil else { return nil }
        let take = UnsentTake(url: file, date: date, duration: Double(pcm.count) / Double(GeminiLive.sampleRate * 2))
        unsent.insert(take, at: 0)
        tidyUp()
        return take
    }

    /// The app runs for weeks. A recording has to go on its day, not at the
    /// next start.
    func tidyUpEveryHour() {
        let timer = Timer(timeInterval: 3_600, repeats: true) { _ in
            MainActor.assumeIsolated { History.shared.tidyUp() }
        }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
    }

    func tidyUp() {
        for take in Self.expired(unsent, keepsHistory: Preferences.shared.keepHistory) {
            Log.write("an old recording was deleted")
            discard(take)
        }
    }

    /// Recordings are kept for a month, or for a day when no history is
    /// wanted, and never more than half a gigabyte. The newest come first.
    static func expired(_ takes: [UnsentTake], keepsHistory: Bool, now: Date = Date()) -> [UnsentTake] {
        let oldest = now.addingTimeInterval(-(keepsHistory ? 30 : 1) * 86_400)
        var size = 0.0
        return takes.filter { take in
            size += take.duration * Double(GeminiLive.sampleRate * 2)
            return take.date < oldest || size > 500_000_000
        }
    }

    func discard(_ take: UnsentTake) {
        try? FileManager.default.removeItem(at: take.url)
        unsent.removeAll { $0.id == take.id }
    }

    private func loadUnsent() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: unsentFolder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        unsent = files.filter { $0.pathExtension == "pcm" }.compactMap { file in
            guard let stamp = Double(file.deletingPathExtension().lastPathComponent) else { return nil }
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return UnsentTake(url: file, date: Date(timeIntervalSince1970: stamp / 1_000),
                              duration: Double(size) / Double(GeminiLive.sampleRate * 2))
        }.sorted { $0.date > $1.date }
        tidyUp()
    }

    // ------------------------------------------------------------ disk

    static func decode(_ data: Data) -> [Entry]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode([Entry].self, from: data)
    }

    private func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        if let known = Self.decode(data) {
            entries = known
        } else {
            // Unreadable is not the same as worthless. Put it aside instead
            // of overwriting it with the next dictation.
            let aside = AppFolder.url.appendingPathComponent("history-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            Log.write("history could not be read, kept as \(aside.lastPathComponent)")
        }
    }

    private func save() {
        guard !Demo.isOn else { return }
        let entries = entries
        let url = url
        disk.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(entries) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Before quitting: everything that is still on its way to the disk.
    func flush() { disk.sync {} }
}
