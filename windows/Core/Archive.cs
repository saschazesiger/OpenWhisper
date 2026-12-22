using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace OpenWhisper;

/// Every finished dictation. Date is UTC. RawText is the wording, when it
/// differs from the text. App is where the text went.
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

/// The history as it lies on the disk: plain JSON, the same as on the Mac.
internal static class Archive
{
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

    /// Two halves of one history, the newest first and nothing twice.
    public static List<Entry> Merge(IEnumerable<Entry> newer, IEnumerable<Entry> older) =>
        newer.Concat(older).GroupBy(entry => entry.Id).Select(same => same.First()).OrderByDescending(entry => entry.Date).ToList();

    /// Recordings are kept for a month, or for a day when no history is
    /// wanted, and never more than half a gigabyte. The newest come first.
    public static List<UnsentTake> Expired(IEnumerable<UnsentTake> takes, bool keepsHistory, DateTime now)
    {
        var oldest = now.AddDays(keepsHistory ? -30 : -1);
        var size = 0.0;
        return takes.Where(take =>
        {
            size += take.Duration * GeminiLive.BytesPerSecond;
            return take.Date < oldest || size > 500_000_000;
        }).ToList();
    }
}
