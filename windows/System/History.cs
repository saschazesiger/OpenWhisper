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

/// Used on the UI thread only.
internal sealed class History
{
    // Above `Shared`: C# fills static fields from top to bottom, and the
    // constructor already needs all of them.
    private static readonly string file = AppFolder.File("history.json");
    /// What is dictated while `file` cannot be read. Later the two are merged.
    private static readonly string meanwhile = AppFolder.File("history-meanwhile.json");
    private static readonly string unsentFolder = AppFolder.File("Unsent");
    private static readonly DateTime epoch = new(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);

    public static readonly History Shared = new();

    public event Action? Changed;

    /// The newest first.
    public IReadOnlyList<Entry> Entries => entries;
    public IReadOnlyList<UnsentTake> Unsent => unsent;

    /// Months of daily use. Older ones fall off the end.
    private const int maximum = 3_000;

    // Replaced, never changed: a list that is being shown or written must not
    // move.
    private List<Entry> entries = new();
    private List<UnsentTake> unsent = new();

    /// Set while another program holds the file. Until it lets go, nothing is
    /// written there, or a list of one would replace the texts of months.
    private IDisposable? waiting;
    /// `meanwhile` holds texts that `file` does not have yet.
    private bool isSplit;
    /// Everything was deleted while `file` could not be touched.
    private bool isCleared;

    private History()
    {
        if (Demo.IsOn) { entries = Demo.Entries(); return; }
        Load();
        LoadUnsent();
    }

    /// The app runs for weeks. A recording has to go on its day, not at the
    /// next start, and sooner once no history is wanted.
    public void Attach()
    {
        if (Demo.IsOn) return;
        Ui.Every(3_600, TidyUp);
        Preferences.Shared.Changed += name => { if (name == nameof(Preferences.KeepHistory)) TidyUp(); };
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
        // Nothing in the old file is wanted any more. While somebody holds it,
        // it cannot be written either, so that happens later.
        isCleared = waiting is not null;
        Save();
        if (Demo.IsOn) return;
        Disk.Flush();
        foreach (var take in unsent.ToArray()) Discard(take);
        try
        {
            // Put aside as unreadable, or written while the file was held.
            foreach (var other in Directory.GetFiles(AppFolder.Path, "history-*")) File.Delete(other);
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
            var take = new UnsentTake(path, date, (double)pcm.Length / GeminiLive.BytesPerSecond);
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

    private void TidyUp()
    {
        foreach (var take in Archive.Expired(unsent, Preferences.Shared.KeepHistory, DateTime.UtcNow))
        {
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
                    ? new UnsentTake(found.FullName, epoch.AddMilliseconds(stamp), (double)found.Length / GeminiLive.BytesPerSecond) : null)
                .OfType<UnsentTake>().OrderByDescending(take => take.Date).ToList();
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return; }
        TidyUp();
    }

    // ------------------------------------------------------------ disk

    private void Load()
    {
        isSplit = Read(meanwhile, out var recent, attempts: 5) == FileState.Read;
        if (recent is not null) entries = recent;
        if (ReadMain(attempts: 5)) return;
        Log.Write("another app holds the history, waiting for it");
        waiting = Ui.Every(5, () =>
        {
            if (!ReadMain()) return;
            waiting?.Dispose();
            waiting = null;
            Log.Write("the history could be read after all");
            Changed?.Invoke();
        });
    }

    /// False: what is in the file is still unknown.
    private bool ReadMain(int attempts = 1)
    {
        var state = Read(file, out var known, attempts);
        if (state == FileState.Held) return false;
        if (known is not null && !isCleared) entries = isSplit ? Archive.Merge(entries, known).Take(maximum).ToList() : known;
        if (!isSplit) return true;
        // One file again. The other one only goes once this one is complete.
        isSplit = false;
        var now = entries;
        Disk.Write(file, () => Archive.Encode(now), then: () => File.Delete(meanwhile));
        return true;
    }

    private static FileState Read(string path, out List<Entry>? found, int attempts = 1)
    {
        var aside = AppFolder.File($"history-unreadable-{(long)(DateTime.UtcNow - epoch).TotalSeconds}.json");
        var state = OwnFile.Load(path, aside, Archive.Decode, out found, attempts);
        if (state == FileState.PutAside) Log.Write($"history could not be read, kept as {Path.GetFileName(aside)}");
        return state;
    }

    private void Save()
    {
        if (!Demo.IsOn)
        {
            var now = entries;
            isSplit = waiting is not null;
            Disk.Write(isSplit ? meanwhile : file, () => Archive.Encode(now));
        }
        Changed?.Invoke();
    }

    /// Before quitting: everything that is still on its way to the disk.
    public void Flush() => Disk.Flush();
}
