using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace OpenWhisper;

// The text on the live card, word by word.
//
// The server sends the whole sentence again every time it hears another
// word. Drawing that as one string would make the card flicker. Here the new
// sentence is compared with the old one, so a word that stays keeps its
// identity, glides to its new place, and only real changes are animated.

/// Breaks are the line breaks in front of the word: 0 in running text, 1 for
/// a new line, 2 for a new paragraph. IsGlued means no space in front:
/// Chinese, Japanese and Thai are written without.
internal readonly record struct Word(int Id, string Text, int Breaks = 0, bool IsGlued = false);

internal static class Words
{
    public readonly record struct Piece(string Text, int Breaks, bool IsGlued);

    /// Splits on white space and remembers the line breaks in between.
    /// Where a language has no spaces, every character is a piece.
    public static List<Piece> Split(string text)
    {
        var result = new List<Piece>();
        var start = -1;                 // of the piece being collected
        var breaks = 0;
        var isGlued = false;            // of the piece being collected
        var followsDirectly = false;    // the last character was no space
        void Flush(int end)
        {
            if (start < 0) return;
            result.Add(new Piece(text.Substring(start, end - start), breaks, isGlued));
            start = -1;
            breaks = 0;
        }
        for (int index = 0, length; index < text.Length; index += length)
        {
            length = Characters.LengthAt(text, index);
            if (char.IsWhiteSpace(text[index]))
            {
                Flush(index);
                if (Characters.IsNewline(text[index])) breaks = Math.Min(2, breaks + 1);
                followsDirectly = false;
            }
            else if (IsSpaceless(Characters.CodeAt(text, index)))
            {
                Flush(index);
                result.Add(new Piece(text.Substring(index, length), breaks, followsDirectly && breaks == 0));
                breaks = 0;
                followsDirectly = true;
            }
            else if (start < 0 && followsDirectly && result.Count > 0 && Characters.IsPunctuation(text, index))
            {
                // A full stop never starts a line.
                var last = result[result.Count - 1];
                result[result.Count - 1] = last with { Text = last.Text + text.Substring(index, length) };
            }
            else
            {
                if (start < 0)
                {
                    isGlued = followsDirectly && result.Count > 0;
                    start = index;
                }
                followsDirectly = true;
            }
        }
        Flush(text.Length);
        if (result.Count > 0) result[0] = result[0] with { Breaks = 0, IsGlued = false };
        return result;
    }

    private static bool IsSpaceless(int code) => code is >= 0x0E00 and <= 0x0EFF or >= 0x3040 and <= 0x30FF
        or >= 0x3400 and <= 0x4DBF or >= 0x4E00 and <= 0x9FFF or >= 0xF900 and <= 0xFAFF or >= 0x20000 and <= 0x2FA1F;

    public static int Count(string text) => Split(text).Count;

    /// What makes two words the same word: letters and digits, ignoring case
    /// and punctuation. "hallo" becoming "Hallo," is not a new word.
    public static string Key(string word)
    {
        var lower = Composed(word).ToLowerInvariant();
        var bare = new StringBuilder(lower.Length + 1);
        for (int index = 0, length; index < lower.Length; index += length)
        {
            length = Characters.LengthAt(lower, index);
            if (lower[index] is 'ß' or 'ẞ') bare.Append("ss");
            else if (Characters.IsLetter(lower, index) || Characters.IsNumber(lower, index)) bare.Append(lower, index, length);
        }
        return bare.Length == 0 ? word : bare.ToString();
    }

    public static List<string> Keys(string text)
    {
        var pieces = Split(text);
        var keys = new List<string>(pieces.Count);
        foreach (var piece in pieces) keys.Add(Key(piece.Text));
        return keys;
    }

    /// "ä" can be one code point or two, and both are the same letter.
    private static string Composed(string word)
    {
        foreach (var c in word)
        {
            if (c < 0x0300) continue;
            try { return word.Normalize(NormalizationForm.FormC); }
            catch (ArgumentException) { return word; }      // half a surrogate pair
        }
        return word;
    }
}

/// Keeps the identity of words while the sentence around them changes.
internal sealed class WordTracker
{
    private Word[] words = Array.Empty<Word>();
    private string[] keys = Array.Empty<string>();
    private int next;

    /// A new list after every update; the one handed out stays as it is.
    public IReadOnlyList<Word> Words => words;

    public void Reset()
    {
        words = Array.Empty<Word>();
        keys = Array.Empty<string>();
    }

    public void Update(string text)
    {
        var fresh = OpenWhisper.Words.Split(text);
        var old = keys;
        var current = new string[fresh.Count];
        for (var index = 0; index < current.Length; index++)
        {
            // Most words are the ones that were there before.
            current[index] = index < words.Length && words[index].Text == fresh[index].Text
                ? old[index] : OpenWhisper.Words.Key(fresh[index].Text);
        }

        // Dictation almost only grows at the end, so most of the work is
        // done by two cheap loops.
        var shorter = Math.Min(old.Length, current.Length);
        var head = 0;
        while (head < shorter && old[head] == current[head]) head++;
        var tail = 0;
        while (tail < shorter - head && old[old.Length - 1 - tail] == current[current.Length - 1 - tail]) tail++;

        var source = new int[current.Length];
        for (var index = 0; index < source.Length; index++)
            source[index] = index < head ? index : index >= current.Length - tail ? index - current.Length + old.Length : -1;

        var oldMiddle = new ArraySegment<string>(old, head, old.Length - tail - head);
        var newMiddle = new ArraySegment<string>(current, head, current.Length - tail - head);
        // The exact comparison is quadratic at worst. A middle this large is
        // a rewritten text, and there the old words have no meaning anyway.
        if (oldMiddle.Count > 0 && newMiddle.Count > 0 && (long)oldMiddle.Count * newMiddle.Count < 400_000)
        {
            foreach (var (before, after) in Difference.Matches(oldMiddle, newMiddle))
                source[head + after] = head + before;
        }

        var result = new Word[current.Length];
        for (var index = 0; index < result.Length; index++)
        {
            var piece = fresh[index];
            var id = source[index] >= 0 ? words[source[index]].Id : ++next;
            result[index] = new Word(id, piece.Text, piece.Breaks, piece.IsGlued);
        }
        words = result;
        keys = current;
    }
}

/// The longest common subsequence, found with the algorithm of Myers. Step
/// by step the same as Swift's `difference(from:)`, so both versions of the
/// app decide the same way where several answers are equally good.
internal static class Difference
{
    /// Pairs of positions that belong together, in order.
    public static List<(int Old, int New)> Matches(IReadOnlyList<string> old, IReadOnlyList<string> current)
    {
        // Numbers compare faster than words.
        var numbers = new Dictionary<string, int>(StringComparer.Ordinal);
        int[] Numbered(IReadOnlyList<string> list)
        {
            var result = new int[list.Count];
            for (var index = 0; index < result.Length; index++)
            {
                if (!numbers.TryGetValue(list[index], out var number)) numbers[list[index]] = number = numbers.Count;
                result[index] = number;
            }
            return result;
        }
        var a = Numbered(old);
        var b = Numbered(current);

        // rows[d][(k + d) / 2] is how far one gets in `a` on diagonal k with
        // d changes.
        var rows = new List<int[]>();
        for (var d = 0; ; d++)
        {
            var before = d == 0 ? null : rows[d - 1];
            var row = new int[d + 1];
            rows.Add(row);
            var isDone = false;
            for (var at = 0; at <= d; at++)
            {
                var k = at * 2 - d;
                var x = before is null ? 0
                    : at == 0 ? before[0]
                    : at == d || before[at - 1] >= before[at] ? before[at - 1] + 1
                    : before[at];
                var y = x - k;
                while (x < a.Length && y >= 0 && y < b.Length && a[x] == b[y]) { x++; y++; }
                row[at] = x;
                if (x >= a.Length && y >= b.Length) { isDone = true; break; }
            }
            if (isDone) break;
        }

        // Back from the end. The diagonal steps are what stayed.
        var matches = new List<(int, int)>();
        int i = a.Length, j = b.Length;
        for (var d = rows.Count - 1; d >= 0; d--)
        {
            int fromX = 0, fromY = 0;
            if (d > 0)
            {
                var before = rows[d - 1];
                var at = (i - j + d) / 2;
                var isInsertion = at == 0 || (at != d && before[at - 1] < before[at]);
                fromX = isInsertion ? before[at] : before[at - 1];
                fromY = fromX - (i - j) + (isInsertion ? -1 : 1);
            }
            while (i > fromX && j > fromY) matches.Add((--i, --j));
            i = fromX;
            j = fromY;
        }
        matches.Reverse();
        return matches;
    }
}

/// Cleans the live preview on the spot, while the sentence is still being
/// spoken. The real clean-up is done by Gemini when the key is released; this
/// only makes the obvious noise disappear at once.
internal static class Tidy
{
    /// Sounds, never words. "um" is missing on purpose: it is a filler in
    /// English and an everyday word in German.
    private static readonly HashSet<string> Fillers = new(StringComparer.Ordinal)
    {
        "äh", "ähm", "ähh", "ähhm", "ähem", "öh", "öhm", "ehm", "hm", "hmm", "mhm",
        "uh", "uhm", "erm", "euh",
    };

    public static bool IsFiller(string word, bool english = false)
    {
        var key = Words.Key(word);
        return Fillers.Contains(key) || (english && key is "um" or "umm");
    }

    /// Without filler sounds. Nothing else is touched.
    public static string FillersRemoved(string text, bool english = false) =>
        Rebuild(Words.Split(text).Where(piece => !IsFiller(piece.Text, english)).ToList(), text);

    /// Without filler sounds and without stuttered repetitions.
    public static string Preview(string text, bool english = false)
    {
        var result = new List<Words.Piece>();
        foreach (var item in Words.Split(text))
        {
            if (IsFiller(item.Text, english)) continue;
            if (result.Count > 0 && item.Breaks == 0 && !item.IsGlued)
            {
                var last = result[result.Count - 1];
                var key = Words.Key(item.Text);
                if (Words.Key(last.Text) == key
                    // "die, die" is grammar. "die die" is a stutter.
                    && !Characters.IsPunctuation(last.Text, Characters.LastIndex(last.Text))
                    && Characters.HasLetter(key))
                {
                    result[result.Count - 1] = last with { Text = item.Text };
                    continue;
                }
            }
            result.Add(item);
        }
        return Rebuild(result, text);
    }

    private static string Rebuild(List<Words.Piece> words, string original)
    {
        if (words.Count == 0) return "";
        var text = new StringBuilder(original.Length);
        var first = words[0].Text;
        // The sentence keeps its capital letter when its first word goes.
        var start = original.TrimStart();
        if (start.Length > 0 && char.IsUpper(start[0]) && char.IsLower(first[0]))
            text.Append(first[0] == 'ß' ? "SS" : char.ToUpperInvariant(first[0]).ToString()).Append(first, 1, first.Length - 1);
        else
            text.Append(first);
        for (var index = 1; index < words.Count; index++)
        {
            var word = words[index];
            if (word.Breaks > 0 && !word.IsGlued) text.Append('\n', word.Breaks);
            else if (!word.IsGlued) text.Append(' ');
            text.Append(word.Text);
        }
        return text.ToString();
    }
}
