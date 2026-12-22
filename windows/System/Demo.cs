using System;
using System.Collections.Generic;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// Made-up data for the screenshots, which show the real windows. Switched on
/// by an environment variable; a normal launch never gets here.
internal static class Demo
{
    public static readonly bool IsOn = Environment.GetEnvironmentVariable("OPENWHISPER_DEMO") == "1";

    public static readonly string Spoken = Tr(
        "could you move the meeting with Sandra from Tuesday no Wednesday to two in the afternoon and tell her the budget is approved",
        "ähm kannst du bitte das Meeting mit Sandra von Dienstag nein Mittwoch auf vierzehn Uhr verschieben und äh ihr sagen dass das Budget bewilligt ist");

    public static readonly string LastText = Tr(
        "Could you move the meeting with Sandra to Wednesday at 2 p.m. and tell her the budget is approved?",
        "Kannst du bitte das Meeting mit Sandra auf Mittwoch, 14 Uhr verschieben und ihr sagen, dass das Budget bewilligt ist?");

    public static readonly IReadOnlyList<string> Vocabulary = new[] { "OpenWhisper", "Kubernetes", "Sandra Aebischer", "Q3-Budget" };

    public static List<Entry> Entries()
    {
        var now = DateTime.UtcNow;
        Entry At(double minutes, double seconds, string app, string text, string? raw = null) =>
            new(now.AddMinutes(-minutes), seconds, text, raw, app);
        return new List<Entry>
        {
            At(4, 9.4, "Slack", LastText, Spoken),
            At(31, 6.1, "Outlook", Tr("Ship the release notes with the build, not after it. People read them once.",
                                      "Schick die Release Notes mit dem Build, nicht danach. Gelesen werden sie nur einmal.")),
            At(85, 21.3, "Notion", Tr(
                "For the move:\n1. Keep the old address alive for two months.\n2. Log every request that still uses it.\n3. Switch it off after a week without any.",
                "Für den Umzug:\n1. Die alte Adresse zwei Monate weiterlaufen lassen.\n2. Jede Anfrage protokollieren, die sie noch benutzt.\n3. Nach einer Woche ohne Anfragen abschalten.")),
            At(1_460, 7.8, "Word", Tr("Note to self: the invoice for the studio is due on the fourteenth.",
                                      "Notiz an mich: Die Rechnung für das Atelier ist am Vierzehnten fällig.")),
            At(1_530, 14.2, "Visual Studio Code", Tr("The error only shows up when a second dictation starts before the first one has arrived.",
                                                     "Der Fehler tritt nur auf, wenn ein zweites Diktat beginnt, bevor das erste angekommen ist.")),
        };
    }
}
