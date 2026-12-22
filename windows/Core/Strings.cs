using System;
using System.Globalization;

namespace OpenWhisper;

/// Two languages, side by side in the code. With so few sentences a string
/// table would only put distance between a button and its words.
internal static class Strings
{
    public static bool IsGerman { get; } = Find();

    public static string Tr(string english, string german) => IsGerman ? german : english;

    private static bool Find()
    {
        var forced = Environment.GetEnvironmentVariable("OPENWHISPER_LANG");
        if (!string.IsNullOrEmpty(forced)) return forced == "de";
        return CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "de";
    }
}
