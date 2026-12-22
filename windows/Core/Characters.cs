using System;
using System.Globalization;

namespace OpenWhisper;

/// Characters as people count them: an emoji, or a letter with its accents,
/// is one. `StringInfo` does the same on today's .NET, but .NET Framework
/// still goes by rules from before emoji, so the app brings its own.
internal static class Characters
{
    /// How many `char` the character at `index` takes up.
    public static int LengthAt(string text, int index)
    {
        // Almost everything is a plain letter followed by another one.
        var next = index + 1;
        if (next >= text.Length) return 1;
        var first = text[index];
        if (first < 0x0300 && text[next] < 0x0300) return first == '\r' && text[next] == '\n' ? 2 : 1;

        var code = CodeAt(text, index);
        var end = index + Size(code);
        if (IsControl(code)) return end - index;
        var previous = code;
        var flags = IsFlag(code) ? 1 : 0;
        while (end < text.Length)
        {
            var coming = CodeAt(text, end);
            var belongs = Extends(text, end, coming)
                || (previous == 0x200D && IsPicture(coming))
                || (IsFlag(coming) && flags == 1)
                || IsSyllable(previous, coming);
            if (!belongs) break;
            flags = IsFlag(coming) ? 2 : flags;
            previous = coming;
            end += Size(coming);
        }
        return end - index;
    }

    public static int Count(string text)
    {
        var count = 0;
        for (var index = 0; index < text.Length; index += LengthAt(text, index)) count++;
        return count;
    }

    /// The first `count` characters.
    public static string Prefix(string text, int count)
    {
        var index = 0;
        for (; count > 0 && index < text.Length; count--) index += LengthAt(text, index);
        return index >= text.Length ? text : text.Substring(0, index);
    }

    /// Where the last character begins, or -1.
    public static int LastIndex(string text)
    {
        var last = -1;
        for (var index = 0; index < text.Length; index += LengthAt(text, index)) last = index;
        return last;
    }

    // What a character is, is decided by its first code point.

    public static bool IsLetter(string text, int index) => Category(text, index) is
        UnicodeCategory.UppercaseLetter or UnicodeCategory.LowercaseLetter or UnicodeCategory.TitlecaseLetter
        or UnicodeCategory.ModifierLetter or UnicodeCategory.OtherLetter or UnicodeCategory.LetterNumber;

    public static bool IsNumber(string text, int index) => Category(text, index) is
        UnicodeCategory.DecimalDigitNumber or UnicodeCategory.LetterNumber or UnicodeCategory.OtherNumber
        || "〇零一二三四五六七八九十百千万萬億亿兆两兩壹贰叁肆伍陆柒捌玖拾佰仟".IndexOf(text[index]) >= 0;

    public static bool IsPunctuation(string text, int index) => Category(text, index) is
        UnicodeCategory.ConnectorPunctuation or UnicodeCategory.DashPunctuation or UnicodeCategory.OpenPunctuation
        or UnicodeCategory.ClosePunctuation or UnicodeCategory.InitialQuotePunctuation
        or UnicodeCategory.FinalQuotePunctuation or UnicodeCategory.OtherPunctuation;

    public static bool IsNewline(char first) => first is >= '\n' and <= '\r' or '\u0085' or '\u2028' or '\u2029';

    public static bool HasLetter(string text) => Any(text, IsLetter);
    public static bool HasNumber(string text) => Any(text, IsNumber);

    private static bool Any(string text, Func<string, int, bool> test)
    {
        for (var index = 0; index < text.Length; index += LengthAt(text, index))
            if (test(text, index)) return true;
        return false;
    }

    /// The code point at `index`. Half a surrogate pair counts as itself.
    public static int CodeAt(string text, int index)
    {
        var first = text[index];
        return char.IsHighSurrogate(first) && index + 1 < text.Length && char.IsLowSurrogate(text[index + 1])
            ? char.ConvertToUtf32(first, text[index + 1]) : first;
    }

    private static UnicodeCategory Category(string text, int index) => CharUnicodeInfo.GetUnicodeCategory(text, index);

    private static int Size(int code) => code > 0xFFFF ? 2 : 1;

    private static bool IsControl(int code) => code < 0x20 || code is >= 0x7F and < 0xA0 or 0x2028 or 0x2029;

    private static bool Extends(string text, int index, int code)
    {
        if (code < 0x0300) return false;
        // Joiner, Thai and Lao AM, half-width voice marks, skin colours, tags.
        if (code is 0x200C or 0x200D or 0x0E33 or 0x0EB3 or 0xFF9E or 0xFF9F
            or >= 0x1F3FB and <= 0x1F3FF or >= 0xE0020 and <= 0xE007F) return true;
        return Category(text, index) is
            UnicodeCategory.NonSpacingMark or UnicodeCategory.SpacingCombiningMark or UnicodeCategory.EnclosingMark;
    }

    private static bool IsFlag(int code) => code is >= 0x1F1E6 and <= 0x1F1FF;

    /// What may follow a joiner: "woman, joiner, laptop" is one picture.
    private static bool IsPicture(int code) => code is >= 0x2190 and <= 0x2BFF or >= 0x1F000 and <= 0x1FAFF;

    /// Korean written in single sounds, which make up one syllable.
    private static bool IsSyllable(int before, int after)
    {
        var isLead = before is >= 0x1100 and <= 0x115F;
        var isBlock = before is >= 0xAC00 and <= 0xD7A3;
        if (after is >= 0x1100 and <= 0x115F or >= 0xAC00 and <= 0xD7A3) return isLead;
        if (after is >= 0x1160 and <= 0x11A7) return isLead || (isBlock && (before - 0xAC00) % 28 == 0) || before is >= 0x1160 and <= 0x11A7;
        if (after is >= 0x11A8 and <= 0x11FF) return isBlock || before is >= 0x1160 and <= 0x11FF;
        return false;
    }
}
