using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenWhisper;

internal enum Doubt { Empty, Shrunk, Gap, EndMissing, Obeyed }

/// Decides whether the cleaned text can be trusted.
///
/// SMART mode is allowed to remove words, and sometimes it removes too many:
/// it can lose a clause, or take a dictated sentence for an instruction. The
/// live preview heard every word, so the two are compared before anything is
/// inserted.
internal static class Plausibility
{
    /// Null: the text can be trusted.
    public static Doubt? Check(string heard, string cleaned)
    {
        var all = Words.Keys(Tidy.Preview(heard));
        var written = Words.Split(cleaned).SelectMany(piece => KeysWithParts(piece.Text)).ToList();
        if (all.Count == 0) return null;
        if (written.Count == 0) return Doubt.Empty;
        // "punkt" and "at" become signs in an address, and signs are no words.
        var spoken = all.Where(word => !Signs.Contains(word)).ToList();

        // Seven number words become one number, so they do not count.
        var countable = spoken.Count(word => !IsQuantity(word));
        if (countable >= 8 && !HasMarker(spoken) && written.Count < countable * 0.4) return Doubt.Shrunk;
        if (countable >= 4 && written.Count < countable * 0.3) return Doubt.Shrunk;

        // A number at the end has to be there too, however it is written.
        var number = Last(spoken, 3).LastOrDefault(word => IsNumber(word) && !Articles.Contains(word));
        if (number is not null && Characters.Count(number) >= 3 && !Last(written, 6).Any(IsNumber)) return Doubt.EndMissing;

        var stems = written.Select(Stem).ToList();
        if (IsObeyed(spoken, written)) return Doubt.Obeyed;

        // Positions of the words with a meaning.
        var content = Enumerable.Range(0, spoken.Count).Where(index => IsContent(spoken[index])).ToList();
        if (content.Count is >= 2 and < 6)
        {
            // Too short for the rules below. Something of it has to be there.
            var known = new HashSet<string>(stems, StringComparer.Ordinal);
            return content.Any(index => known.Contains(Stem(spoken[index]))) || HasMarker(spoken) ? null : Doubt.Shrunk;
        }
        if (content.Count < 6) return null;

        // The longest stretch of meaningful words that has disappeared.
        // Somebody who corrects himself takes a few back, so it is given
        // more room there.
        var stays = Aligned(content.Select(index => Stem(spoken[index])).ToList(), stems);
        // "Daten Blatt" may have become one word.
        var whole = new HashSet<string>(written, StringComparer.Ordinal);
        for (var index = 0; index < content.Count; index++)
        {
            if (stays[index]) continue;
            var at = content[index];
            stays[index] = (at > 0 && whole.Contains(spoken[at - 1] + spoken[at]))
                || (at + 1 < spoken.Count && whole.Contains(spoken[at] + spoken[at + 1]));
        }
        var first = 0;
        for (var index = 0; index <= content.Count; index++)
        {
            if (index < content.Count && !stays[index]) continue;
            var missing = index - first;
            if (missing > 0)
            {
                var isAtEnd = index == content.Count;
                var from = content[first];
                var to = isAtEnd ? spoken.Count - 1 : content[index];
                var marker = to;
                while (marker >= from && !Markers.Contains(spoken[marker])) marker--;
                if (marker >= from)
                {
                    // What comes after "nein" replaces what came before, so
                    // that part has to be in the text. "Falsch" and "Moment"
                    // are everyday words as well.
                    var after = 0;
                    for (var lost = first; lost < index; lost++) if (content[lost] > marker) after++;
                    if (isAtEnd && after >= 3) return Doubt.EndMissing;
                    if (missing >= 11 || after >= GapLimit) return Doubt.Gap;
                }
                else
                {
                    // The end is what gets lost most often.
                    if (isAtEnd && missing >= 3) return Doubt.EndMissing;
                    if (missing >= GapLimit) return Doubt.Gap;
                }
            }
            first = index + 1;
        }
        return null;
    }

    /// One spoken sentence often has no more than four words with a meaning.
    private const int GapLimit = 4;

    private static IEnumerable<string> Last(List<string> words, int count) => words.Skip(Math.Max(0, words.Count - count));

    /// "anna.muster@beispiel.ch" is one word on paper and four when spoken.
    private static List<string> KeysWithParts(string word)
    {
        var keys = new List<string>();
        var whole = Words.Key(word);
        if (whole.Length == 0) return keys;
        keys.Add(whole);
        var parts = new List<string>();
        var start = -1;
        for (int index = 0, length; index < word.Length; index += length)
        {
            length = Characters.LengthAt(word, index);
            var belongs = Characters.IsLetter(word, index) || Characters.IsNumber(word, index);
            if (belongs && start < 0) start = index;
            if (belongs || start < 0) continue;
            parts.Add(Words.Key(word.Substring(start, index - start)));
            start = -1;
        }
        if (start >= 0) parts.Add(Words.Key(word.Substring(start)));
        if (parts.Count > 1 && parts.Any(part => Characters.Count(part) > 1 && Characters.HasLetter(part))) keys.AddRange(parts);
        return keys;
    }

    /// Which of the spoken words appear in the text, in order.
    private static bool[] Aligned(List<string> spoken, List<string> written)
    {
        var near = new HashSet<string>(written, StringComparer.Ordinal);
        if ((long)spoken.Count * written.Count >= 4_000_000) return spoken.Select(near.Contains).ToArray();
        // The longest common subsequence, by the same means as the card.
        var stays = new bool[spoken.Count];
        foreach (var (old, _) in Difference.Matches(spoken, written)) stays[old] = true;
        // A word that only moved is not lost. Common ones do not count, or
        // they would hide a gap.
        for (var index = 0; index < stays.Length; index++)
            if (!stays[index] && Characters.Count(spoken[index]) >= 5 && near.Contains(spoken[index])) stays[index] = true;
        return stays;
    }

    // ------------------------------------------------------------ commands

    /// The stems are what is left of the command in other forms of the word.
    private sealed class Command
    {
        public Command(string forms, params string[] stems)
        {
            Forms = new HashSet<string>(forms.Split(' '), StringComparer.Ordinal);
            Stems = stems;
        }

        public HashSet<string> Forms { get; }
        public string[] Stems { get; }
    }

    /// SMART carries out spoken editing commands, and Google offers no switch
    /// against it. "Lösch bitte die alte Datei" in a message to a colleague
    /// is not meant for the app. If such a word was heard and is gone from
    /// the result, it was obeyed instead of written down.
    private static readonly Command[] Commands =
    {
        new("lösch lösche löscht löschen", "lösch"), new("streich streiche streicht streichen", "streich", "strich"),
        new("entfern entferne entfernt entfernen", "entfern"), new("formulier formuliere formulieren", "formulier"),
        new("umformulier umformulieren", "formulier"), new("formatier formatiere formatieren", "format"),
        new("ignorier ignoriere ignorieren", "ignor"), new("übersetz übersetze übersetzen", "übersetz"),
        new("delete", "delet"), new("remove", "remov"), new("erase", "eras"), new("rewrite", "rewrit"),
        new("rephrase", "rephras"), new("ignore", "ignor"), new("translate", "translat"),
    };

    private static bool IsObeyed(List<string> spoken, List<string> written)
    {
        bool IsTakenBack(string word) => Markers.Contains(word) && !written.Contains(word);
        for (var index = 0; index < spoken.Count; index++)
        {
            var command = Commands.FirstOrDefault(one => one.Forms.Contains(spoken[index]));
            if (command is null) continue;
            if (written.Any(word => command.Stems.Any(word.Contains))) continue;
            // "am Montag, nein warte, streich das, am Dienstag" is meant for
            // the app, and following it is right. Then the "nein" is gone too.
            var before = Math.Max(0, index - 4);
            if (spoken.GetRange(before, index - before).Any(IsTakenBack)) continue;
            // "Lösch die Datei, nein, verschieb sie" takes the command back,
            // "löschen, äh, entfernen" replaces it.
            var next = spoken.GetRange(index + 1, Math.Min(spoken.Count, index + 8) - index - 1);
            if (next.Any(IsTakenBack)) continue;
            // "ich meine", but not "meine Nachricht".
            if (Enumerable.Range(1, Math.Max(0, next.Count - 1)).Any(at => (next[at - 1], next[at]) is ("ich", "meine") or ("i", "mean"))) continue;
            if (next.Take(2).Any(other => written.Contains(other)
                && Commands.Any(one => one.Forms.Contains(other) && one.Stems[0] != command.Stems[0]))) continue;
            return true;
        }
        return false;
    }

    /// Words with which people take back what they just said.
    private static readonly HashSet<string> Markers = new(StringComparer.Ordinal)
    {
        "nein", "nee", "warte", "moment", "quatsch", "sorry", "falsch", "korrektur", "korrigiere", "vielmehr", "besser",
        "no", "wait", "actually", "scratch", "rather", "correction",
        "non", "pardon", "plutôt", "anzi", "scusa", "perdón", "mejor",
    };

    private static readonly HashSet<string> Signs = new(StringComparer.Ordinal)
    {
        "punkt", "dot", "at", "ät", "slash", "schrägstrich", "unterstrich", "underscore", "bindestrich", "www",
        "point", "punto", "arobase", "chiocciola", "arroba", "barra",
    };

    private static bool HasMarker(List<string> words) => words.Any(Markers.Contains);

    // ------------------------------------------------------------ words

    /// The first letters: endings change when a sentence is tidied up.
    private static string Stem(string word) => Characters.Prefix(word, 5);

    /// Words that carry meaning. Those that are in every sentence prove
    /// nothing, and numbers are written differently from how they are said.
    private static bool IsContent(string word) => Characters.Count(word) >= 4 && !Common.Contains(word) && !IsQuantity(word);

    private static readonly HashSet<string> Common = new(StringComparer.Ordinal)
    {
        "aber", "alle", "allem", "allen", "alles", "also", "andere", "anderen", "auch", "beim", "bitte", "dann", "dabei", "dafür",
        "damit", "dass", "dein", "deine", "deinen", "denn", "dich", "dies", "diese", "diesem", "diesen", "dieser", "dieses", "doch",
        "dort", "durch", "eben", "eigentlich", "eine", "einem", "einen", "einer", "eines", "einfach", "etwa", "etwas", "euch",
        "genau", "gibt", "habe", "haben", "habt", "halt", "hast", "hatte", "hatten", "heisst", "hier", "ihre", "ihrem", "ihren",
        "immer", "irgendwie", "jede", "jeden", "jetzt", "kann", "kannst", "kein", "keine", "keinen", "können", "könnte", "könnten",
        "machen", "macht", "mehr", "mein", "meine", "meinen", "mich", "muss", "müssen", "nach", "nicht", "nichts", "noch",
        "nochmal", "oder", "ohne", "quasi", "schon", "sehr", "sein", "seine", "seinen", "selbst", "sich", "sind", "sollen",
        "sollte", "sollten", "sondern", "sonst", "sozusagen", "über", "überhaupt", "unser", "unsere", "unter", "viel", "vielleicht",
        "waren", "wäre", "weil", "welche", "wenn", "werden", "wieder", "will", "wird", "wirklich", "wollen", "wollte", "worden",
        "wurde", "wurden", "würde", "würden", "ziemlich", "zwar", "zwischen",
        "about", "actually", "again", "also", "been", "being", "both", "could", "does", "doing", "done", "each", "from", "have",
        "having", "here", "into", "just", "kind", "know", "like", "maybe", "mean", "more", "most", "much", "only", "over",
        "please", "really", "should", "some", "something", "sort", "such", "than", "that", "their", "them", "then", "there",
        "these", "they", "this", "those", "very", "want", "well", "were", "what", "when", "where", "which", "while", "will",
        "with", "would", "your", "you're", "yeah",
    };

    /// Digits and number words, also joined: "zweitausendsechsundzwanzig",
    /// "zwölften", "seventy".
    public static bool IsNumber(string word)
    {
        if (Characters.HasNumber(word) || SpelledOut.Contains(word)) return true;
        // Taken apart from the front. If nothing but number parts is left,
        // it is a number.
        if (Characters.Count(word) < 4) return false;
        var hasRoot = false;
        for (var at = 0; at < word.Length;)
        {
            var part = Array.Find(Parts, one => string.CompareOrdinal(word, at, one, 0, one.Length) == 0);
            if (part is null) return false;
            if (part.Length > 3 || part == "elf") hasRoot = true;
            at += part.Length;
        }
        return hasRoot;      // "Enten" is made of endings only
    }

    private static readonly HashSet<string> SpelledOut = new(StringComparer.Ordinal)
    {
        "null", "ein", "eins", "eine", "zwei", "zwo", "drei", "vier", "fünf", "sechs", "acht", "neun", "zehn", "elf", "zwölf",
        "komma", "prozent", "halb", "viertel", "uhr", "franken", "euro", "dollar", "rappen", "cent", "plus", "strich", "minus",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "point", "percent",
        "dollars", "euros", "francs", "oclock", "half", "quarter",
        "january", "januar", "februar", "february", "märz", "march", "april", "juni", "june", "juli", "july", "august",
        "september", "oktober", "october", "november", "dezember", "december",
    };

    private static readonly HashSet<string> Articles = new(StringComparer.Ordinal) { "ein", "eine", "one" };

    /// Words that may turn into digits and signs: numbers, units, and the
    /// numbers of the neighbouring languages. Only good for saying that a
    /// missing word proves nothing, because many mean something else too.
    private static bool IsQuantity(string word) => IsNumber(word) || Quantities.Contains(word)
        || Tens.Any(start => word.StartsWith(start, StringComparison.Ordinal))
        || DutchTens.Any(ending => word.EndsWith(ending, StringComparison.Ordinal));

    private static readonly HashSet<string> Quantities = new(StringComparer.Ordinal)
    {
        "millimeter", "zentimeter", "zentimetern", "meter", "metern", "kilometer", "kilometern", "quadratmeter", "kubikmeter",
        "stundenkilometer", "stundenkilometern", "gramm", "kilo", "kilogramm", "liter", "litern", "grad", "minuten", "stunden", "sekunden",
        "centimeters", "meters", "kilometers", "feet", "foot", "inches", "pounds", "ounces", "degrees", "grams", "liters",
        // French
        "zéro", "deux", "trois", "quatre", "cinq", "sept", "huit", "neuf", "onze", "douze", "treize", "quatorze", "quinze", "seize",
        "vingt", "vingts", "cent", "cents", "mille", "heure", "heures", "virgule", "pour", "centimes", "mètres",
        "janvier", "février", "mars", "avril", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre",
        // Italian
        "zero", "due", "tre", "quattro", "cinque", "sette", "otto", "nove", "dieci", "undici", "dodici", "tredici", "quattordici",
        "quindici", "sedici", "diciassette", "diciotto", "diciannove", "cento", "mila", "virgola", "centesimi", "metri",
        "gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "dicembre",
        // Spanish and Portuguese
        "cero", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "doce", "trece", "catorce", "quince",
        "dieciséis", "diecisiete", "dieciocho", "diecinueve", "veinte", "cien", "ciento", "quinientos", "setecientos", "novecientos",
        "coma", "céntimos", "metros", "enero", "febrero", "abril", "mayo", "junio", "julio", "septiembre", "octubre",
        "noviembre", "diciembre",
        "dois", "duas", "quatro", "sete", "oito", "treze", "quatorze", "dezasseis", "dezassete", "dezoito", "dezanove", "vinte",
        "vírgula", "horas", "cêntimos", "janeiro", "fevereiro", "março", "maio", "junho", "julho", "setembro", "outubro", "dezembro",
        // Dutch
        "twee", "drie", "vijf", "zeven", "negen", "tien", "twaalf", "dertien", "veertien", "vijftien", "zestien", "zeventien",
        "achttien", "negentien", "honderd", "duizend", "procent",
        "januari", "februari", "maart", "augustus",
    };

    private static readonly string[] Tens =
    {
        "trent", "quarant", "cinquant", "soixant", "ventun", "ventid", "ventit", "ventiq", "ventic", "ventis", "ventin", "venti",
        "sessant", "settant", "ottant", "novant", "duecento", "trecento", "quattrocento", "cinquecento", "duemila", "tremila",
        "veinti", "treint", "cuarent", "cincuent", "sesent", "setent", "ochent", "novent", "doscient", "trescient", "cuatrocient",
        "trint", "quarent", "cinquent", "sessent", "oitent", "duzent", "trezent", "quinhent",
    };

    private static readonly string[] DutchTens = { "twintig", "dertig", "veertig", "vijftig", "zestig", "zeventig", "tachtig", "negentig" };

    /// Longest first, so that "sieben" is not read as "sieb" and a rest.
    private static readonly string[] Parts = new[]
    {
        "null", "eins", "ein", "zwei", "zwanzig", "zwan", "zwölf", "drei", "dreissig", "vier", "fünf", "sechs", "sech", "sieben",
        "sieb", "acht", "neun", "zehn", "elf", "hundert", "tausend", "million", "milliarde", "und", "zig", "ssig", "sten", "ste",
        "ten", "ter", "tes", "te", "en", "er", "es",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "eleven", "twelve", "thir", "fif", "for", "twen",
        "teen", "ty", "hundred", "thousand", "first", "second", "third", "th",
    }.OrderByDescending(part => part.Length).ToArray();
}
