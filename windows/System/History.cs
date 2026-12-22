using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;

namespace OpenWhisper;

// Every finished dictation, on disk, in plain JSON. The same format as on the
// Mac.
//
// The file sits in the app's own folder and nowhere else. Audio is not kept,
// with one exception: when a dictation could not be turned into text, its
// recording is saved, so that nothing has to be said twice.

/// Date is UTC. RawText is the wording, when it differs from the text. App is
/// where the text went.
internal sealed record Entry(DateTime Date, double Duration, string Text, string? RawText = null, string? App = null)
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public int Words => OpenWhisper.Words.Count(Text);
}

/// A recording that never became text. Date is UTC.
internal sealed record UnsentTake(string Path, DateTime Date, double Duration)
{
    public string Id => System.IO.Path.GetFileName(Path);
}

/// Used on the UI thread only.
internal sealed class History
{
    // Above `Shared`: C# fills static fields from top to bottom, and the
    // constructor already needs all three.
    private static readonly string file = AppFolder.File("history.json");
    private static readonly string unsentFolder = AppFolder.File("Unsent");
    private static readonly DateTime epoch = new(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);

    public static readonly History Shared = new();

    public event Action? Changed;

    /// The newest first.
    public IReadOnlyList<Entry> Entries => entries;
    public IReadOnlyList<UnsentTake> Unsent => unsent;

    /// Months of daily use. Older ones fall off the end.
    private const int maximum = 3_000;
    private const int bytesPerSecond = GeminiLive.SampleRate * 2;

    // Replaced, never changed: a list that is being shown or written must not
    // move.
    private List<Entry> entries = new();
    private List<UnsentTake> unsent = new();

    private History()
    {
        if (Demo.IsOn) { entries = Demo.Entries(); return; }
        Load();
        LoadUnsent();
    }

    // ------------------------------------------------------------ editing

    public void Add(Entry entry)
    {
        if (!Preferences.Shared.KeepHistory) return;
        var fresh = new List<Entry>(entries.Count + 1) { entry };
        fresh.AddRange(entries.Take(maximum - 1));
        entries = fresh;
        Save();
    }

    public void Delete(Entry entry)
    {
        entries = entries.Where(other => other.Id != entry.Id).ToList();
        Save();
    }

    /// Everything, recordings included.
    public void Clear()
    {
        entries = new();
        Save();
        foreach (var take in unsent.ToArray()) Discard(take);
        try
        {
            foreach (var aside in Directory.GetFiles(AppFolder.Path, "history-unreadable-*")) File.Delete(aside);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }

    public IReadOnlyList<Entry> Search(string query)
    {
        var wanted = query.Trim();
        if (wanted.Length == 0) return entries;
        var compare = CultureInfo.CurrentCulture.CompareInfo;
        bool Has(string? text) => text is not null && compare.IndexOf(text, wanted, CompareOptions.IgnoreCase) >= 0;
        return entries.Where(entry => Has(entry.Text) || Has(entry.App)).ToList();
    }

    // ------------------------------------------------------------ unsent

    public UnsentTake? Keep(byte[] pcm)
    {
        // Less than a quarter of a second is no sentence.
        if (Demo.IsOn || pcm.Length <= GeminiLive.SampleRate / 2) return null;
        try
        {
            Directory.CreateDirectory(unsentFolder);
            var date = DateTime.UtcNow;
            var stamp = (long)(date - epoch).TotalMilliseconds;
            string path;
            while (File.Exists(path = Path.Combine(unsentFolder, stamp + ".pcm"))) stamp++;
            Disk.WriteWhole(path, pcm);
            var take = new UnsentTake(path, date, (double)pcm.Length / bytesPerSecond);
            unsent = unsent.Prepend(take).ToList();
            TidyUp();
            Changed?.Invoke();
            return take;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Log.Write($"a recording could not be saved: {error.GetType().Name}");
            return null;
        }
    }

    /// Recordings are kept for a month, or for a day when no history is
    /// wanted, and never more than half a gigabyte.
    private void TidyUp()
    {
        var oldest = DateTime.UtcNow.AddDays(Preferences.Shared.KeepHistory ? -30 : -1);
        var size = 0.0;
        foreach (var take in unsent.ToArray())
        {
            size += take.Duration * bytesPerSecond;
            if (take.Date >= oldest && size <= 500_000_000) continue;
            Log.Write("an old recording was deleted");
            Discard(take);
        }
    }

    public void Discard(UnsentTake take)
    {
        try { File.Delete(take.Path); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        unsent = unsent.Where(other => other.Id != take.Id).ToList();
        Changed?.Invoke();
    }

    private void LoadUnsent()
    {
        if (!Directory.Exists(unsentFolder)) return;
        try
        {
            unsent = new DirectoryInfo(unsentFolder).GetFiles("*.pcm")
                .Select(found => long.TryParse(Path.GetFileNameWithoutExtension(found.Name), NumberStyles.None, CultureInfo.InvariantCulture, out var stamp)
                                 && stamp < 253_000_000_000_000
                    ? new UnsentTake(found.FullName, epoch.AddMilliseconds(stamp), (double)found.Length / bytesPerSecond) : null)
                .OfType<UnsentTake>().OrderByDescending(take => take.Date).ToList();
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return; }
        TidyUp();
    }

    // ------------------------------------------------------------ disk

    private void Load()
    {
        if (!File.Exists(file)) return;
        try
        {
            entries = Decode(File.ReadAllText(file));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or FormatException)
        {
            // Unreadable is not the same as worthless. Put it aside instead
            // of overwriting it with the next dictation.
            var aside = AppFolder.File($"history-unreadable-{(long)(DateTime.UtcNow - epoch).TotalSeconds}.json");
            try { File.Move(file, aside); }
            catch (Exception problem) when (problem is IOException or UnauthorizedAccessException) { }
            Log.Write($"history could not be read, kept as {Path.GetFileName(aside)}");
        }
    }

    /// Throws FormatException.
    public static List<Entry> Decode(string text)
    {
        if (Json.Parse(text) is not List<object?> list) throw new FormatException("not a list");
        return list.Select(item =>
        {
            if (item is not Dictionary<string, object?> map
                || map.GetValueOrDefault("text") is not string words
                || map.GetValueOrDefault("date") is not string date
                || map.GetValueOrDefault("duration") is not double duration) throw new FormatException("not an entry");
            var when = DateTime.Parse(date, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal);
            return new Entry(when, duration, words, map.GetValueOrDefault("rawText") as string, map.GetValueOrDefault("app") as string)
            {
                Id = map.GetValueOrDefault("id") is string id && Guid.TryParse(id, out var known) ? known : Guid.NewGuid(),
            };
        }).ToList();
    }

    public static string Encode(IEnumerable<Entry> entries) => Json.Write(entries.Select(entry =>
    {
        var map = new Dictionary<string, object?>
        {
            ["id"] = entry.Id.ToString("D").ToUpperInvariant(),
            ["date"] = entry.Date.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture),
            ["duration"] = entry.Duration,
            ["text"] = entry.Text,
        };
        if (entry.RawText is not null) map["rawText"] = entry.RawText;
        if (entry.App is not null) map["app"] = entry.App;
        return (object?)map;
    }).ToList());

    private void Save()
    {
        if (!Demo.IsOn)
        {
            var now = entries;
            Disk.Write(file, () => Encode(now));
        }
        Changed?.Invoke();
    }

    /// Before quitting: everything that is still on its way to the disk.
    public void Flush() => Disk.Flush();
}
