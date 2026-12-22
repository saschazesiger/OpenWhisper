using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace OpenWhisper;

/// The languages offered in the settings. Gemini hears many more on its own
/// ("automatic"). Naming one makes short sentences more reliable.
///
/// Id is BCP-47, as Gemini wants it; empty means automatic. Name is the name
/// in the language itself.
internal sealed record SpokenLanguage(string Id, string Name)
{
    public static readonly SpokenLanguage Automatic = new("", "");

    public static readonly IReadOnlyList<SpokenLanguage> All = new SpokenLanguage[]
    {
        new("de-DE", "Deutsch"), new("en-US", "English"),
        new("fr-FR", "Français"), new("it-IT", "Italiano"),
        new("es-ES", "Español"), new("pt-PT", "Português"),
        new("nl-NL", "Nederlands"), new("sv-SE", "Svenska"),
        new("da-DK", "Dansk"), new("nb-NO", "Norsk"),
        new("fi-FI", "Suomi"), new("pl-PL", "Polski"),
        new("cs-CZ", "Čeština"), new("ru-RU", "Русский"),
        new("uk-UA", "Українська"), new("tr-TR", "Türkçe"),
        new("ar-EG", "العربية"), new("hi-IN", "हिन्दी"),
        new("ja-JP", "日本語"), new("ko-KR", "한국어"),
        new("zh-CN", "中文"),
    };

    public static SpokenLanguage Find(string id) => All.FirstOrDefault(language => language.Id == id) ?? Automatic;

    /// The language of Windows, if it is one of the list.
    public static SpokenLanguage OfSystem() => OfSystem(new[] { CultureInfo.CurrentUICulture.Name });

    public static SpokenLanguage OfSystem(IReadOnlyList<string> preferred)
    {
        if (preferred.Count == 0) return Automatic;
        // The whole code: Filipino is "fil", and its first two letters are Finnish.
        var first = preferred[0].Split('-')[0].ToLowerInvariant();
        return All.FirstOrDefault(language => language.Id.StartsWith(first + "-", StringComparison.Ordinal)) ?? Automatic;
    }
}

/// Names and terms Gemini should spell correctly, as they are typed in the
/// settings: one line, separated by commas.
internal static class Vocabulary
{
    public const int Maximum = 1_000;

    public static List<string> Parse(string text)
    {
        var words = new List<string>();
        var known = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var part in text.Split(',', ';', '\n', '\r', '\v', '\f', '\u0085', '\u2028', '\u2029'))
        {
            var word = part.Trim();
            if (word.Length == 0 || Characters.Count(word) > 80 || words.Count >= Maximum || !known.Add(word)) continue;
            words.Add(word);
        }
        return words;
    }

    public static string Text(IEnumerable<string> words) => string.Join(", ", words);
}
