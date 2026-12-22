using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace OpenWhisper;

// The messages of the Gemini Live API, as far as dictation needs them.
//
// One dictation is one turn. The app says when speech begins and when it
// ends (`activityStart`, `activityEnd`), because it knows exactly: that is
// when the key goes down and up. Google's own pause detection stays off. It
// splits a dictation at every breath, and text has been lost at the seams.

internal enum GeminiMode
{
    /// Fillers, repetitions and corrected slips are removed, lists and
    /// numbers are formatted.
    Smart,
    /// Every word as spoken.
    Verbatim,
}

internal enum GeminiEventKind { SetupComplete, Interim, Final, Complete, GoAway, Failure }

/// Text is the transcript, or the code of a failure.
internal readonly record struct GeminiEvent(GeminiEventKind Kind, string Text = "", string Message = "");

internal static class GeminiLive
{
    public const string Model = "gemini-transcribe-live-1";
    public const int SampleRate = 16_000;
    /// 16 bit, mono.
    public const int BytesPerSecond = SampleRate * 2;
    /// Google accepts ten minutes per connection. The app stops earlier.
    public const double LongestTake = 9.5 * 60;

    // ------------------------------------------------------------ to Gemini

    public static string Setup(GeminiMode mode, IReadOnlyList<string> languages, IReadOnlyList<string> vocabulary)
    {
        var transcription = new Dictionary<string, object?>();
        if (vocabulary.Count > 0) transcription["customVocabulary"] = vocabulary.Take(1_000).ToList();
        if (languages.Count > 0) transcription["languageCodes"] = languages;
        transcription["mode"] = mode == GeminiMode.Smart ? "SMART" : "VERBATIM";
        return Json.Write(new Dictionary<string, object?>
        {
            ["setup"] = new Dictionary<string, object?>
            {
                ["generationConfig"] = new Dictionary<string, object?> { ["responseModalities"] = new[] { "TEXT" } },
                ["inputAudioTranscription"] = transcription,
                ["model"] = "models/" + Model,
                ["realtimeInputConfig"] = new Dictionary<string, object?>
                {
                    ["automaticActivityDetection"] = new Dictionary<string, object?> { ["disabled"] = true },
                },
            },
        });
    }

    public const string ActivityStart = "{\"realtimeInput\":{\"activityStart\":{}}}";
    public const string ActivityEnd = "{\"realtimeInput\":{\"activityEnd\":{}}}";

    /// Written by hand: this runs 16 times a second while someone speaks.
    public static string Audio(ArraySegment<byte> pcm) =>
        "{\"realtimeInput\":{\"audio\":{\"data\":\"" + Convert.ToBase64String(pcm.Array!, pcm.Offset, pcm.Count)
            + "\",\"mimeType\":\"audio/pcm;rate=16000\"}}}";

    // ------------------------------------------------------------ from Gemini

    /// One message can carry several events. Text comes before completion,
    /// so a message with both is never mistaken for an empty answer.
    public static IReadOnlyList<GeminiEvent> Events(string json)
    {
        var events = new List<GeminiEvent>();
        object? parsed;
        try { parsed = Json.Parse(json); }
        catch (FormatException) { return events; }
        if (parsed is not Dictionary<string, object?> root) return events;

        if (Map(root, "error") is { } error)
        {
            var code = Text(error, "code") ?? Text(error, "status")
                ?? (error.TryGetValue("code", out var number) && number is double status
                    ? status.ToString(CultureInfo.InvariantCulture) : "unknown");
            events.Add(new GeminiEvent(GeminiEventKind.Failure, code, Text(error, "message") ?? code));
        }
        if (root.ContainsKey("setupComplete")) events.Add(new GeminiEvent(GeminiEventKind.SetupComplete));
        if (Map(root, "serverContent") is { } content)
        {
            if (Map(content, "interimInputTranscription") is { } interim && Text(interim, "text") is { } heard)
                events.Add(new GeminiEvent(GeminiEventKind.Interim, heard));
            // A missing text is meaningful: it is how an empty result looks.
            if (Map(content, "inputTranscription") is { } final)
                events.Add(new GeminiEvent(GeminiEventKind.Final, Text(final, "text") ?? ""));
            if (IsTrue(content, "generationComplete") || IsTrue(content, "turnComplete"))
                events.Add(new GeminiEvent(GeminiEventKind.Complete));
        }
        if (root.ContainsKey("goAway")) events.Add(new GeminiEvent(GeminiEventKind.GoAway));
        return events;
    }

    private static Dictionary<string, object?>? Map(Dictionary<string, object?> source, string key) =>
        source.TryGetValue(key, out var value) ? value as Dictionary<string, object?> : null;

    private static string? Text(Dictionary<string, object?> source, string key) =>
        source.TryGetValue(key, out var value) ? value as string : null;

    private static bool IsTrue(Dictionary<string, object?> source, string key) =>
        source.TryGetValue(key, out var value) && value is true;
}

/// Collects what arrives during one turn.
internal sealed class TurnText
{
    private readonly GeminiMode mode;
    private string earlier = "";      // heard in segments that are already closed
    private string interim = "";

    public TurnText(GeminiMode mode) => this.mode = mode;

    /// The finished text. SMART sends the whole text every time, so it
    /// replaces; VERBATIM sends the next piece, so it is added.
    public string Finished { get; private set; } = "";
    /// Everything heard, word for word, including what SMART removed later.
    public string Heard { get; private set; } = "";
    public bool HasFinal { get; private set; }

    public string Preview => Join(Finished, interim);

    public void ApplyInterim(string words)
    {
        var text = words.Trim();
        if (text.Length == 0) return;
        // Interim text normally repeats the whole turn. Should the server
        // ever start over in the middle, the earlier part must not vanish.
        var before = Words.Keys(interim);
        var after = Words.Keys(text);
        if (before.Count >= 6 && after.Count * 2 < before.Count && before[0] != after.FirstOrDefault())
        {
            earlier = Join(earlier, interim);
            if (!HasFinal) Finished = "";
        }
        interim = text;
        Heard = Join(earlier, interim);
    }

    public void ApplyFinal(string words)
    {
        var text = words.Trim();
        // Some messages carry only metadata. They must not wipe a text that
        // has already arrived.
        if (text.Length == 0 && Finished.Length > 0) return;
        Finished = mode == GeminiMode.Smart || text.StartsWith(Finished, StringComparison.Ordinal) ? text : Join(Finished, text);
        HasFinal = true;
        earlier = Heard;
        interim = "";
    }

    private static string Join(string a, string b) => a.Length == 0 ? b : b.Length == 0 ? a : a + " " + b;
}
